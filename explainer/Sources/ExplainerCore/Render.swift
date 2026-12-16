import AVFoundation
import UniformTypeIdentifiers
import WebKit

struct Failure: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}

struct Settings: Codable {
    let width, height, fps, frames: Int
    let transparent: Bool
    var duration: Double { Double(frames) / Double(fps) }
    var size: CGSize { CGSize(width: width, height: height) }
    var codec: AVVideoCodecType { transparent ? .hevcWithAlpha : .h264 }
}

// Serve only the frozen source tree. No file URL access is granted to WebKit.
@MainActor final class Scene: NSObject, WKURLSchemeHandler, WKNavigationDelegate {
    let root: URL
    let settings: Settings
    private var web: WKWebView!
    private var failure: Error?
    private var ready = false

    init(root: URL, settings: Settings) {
        self.root = root
        self.settings = settings
    }

    func webView(_ webView: WKWebView, start task: WKURLSchemeTask) {
        do {
            guard let url = task.request.url, url.host == "source" else {
                throw Failure("Invalid asset URL")
            }
            let file = try child(root, String(url.path.dropFirst()))
            var data = try Data(contentsOf: file)
            let mime =
                UTType(filenameExtension: file.pathExtension)?.preferredMIMEType
                ?? "application/octet-stream"
            if file.lastPathComponent == "index.html" {
                let policy = """
                    <!doctype html><meta charset="utf-8">
                    <meta http-equiv="Content-Security-Policy" content="default-src 'none'; script-src explainer: 'unsafe-inline'; style-src explainer: 'unsafe-inline'; img-src explainer: data:; font-src explainer: data:; connect-src explainer:; base-uri 'none'; form-action 'none'">
                    <meta http-equiv="x-dns-prefetch-control" content="off">
                    <script>
                    for (const key of ['RTCPeerConnection','webkitRTCPeerConnection','WebTransport']) {
                      Object.defineProperty(window, key, {value:undefined, configurable:false});
                    }
                    window.__issues = [];
                    for (const event of ['error','unhandledrejection','securitypolicyviolation']) {
                      addEventListener(event, e => __issues.push(String(e.message || e.reason || e.blockedURI || e.target.src || 'Asset failed')), true);
                    }
                    </script>
                    """
                data = Data(policy.utf8) + data
            }
            task.didReceive(
                URLResponse(
                    url: url, mimeType: mime, expectedContentLength: data.count,
                    textEncodingName: nil))
            task.didReceive(data)
            task.didFinish()
        } catch {
            failure = error
            task.didFailWithError(error)
        }
    }

    func webView(_ webView: WKWebView, stop task: WKURLSchemeTask) {}
    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction) async
        -> WKNavigationActionPolicy
    {
        guard !ready, action.request.url?.absoluteString == "explainer://source/index.html" else {
            failure = Failure("Navigation outside index.html is disabled")
            return .cancel
        }
        return .allow
    }
    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { ready = true }
    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        failure = error
    }
    func webView(
        _ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!,
        withError error: Error
    ) { failure = error }
    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        failure = Failure("WebKit process stopped")
    }

    func open() async throws {
        _ = NSApplication.shared
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        config.setURLSchemeHandler(self, forURLScheme: "explainer")
        config.preferences.javaScriptCanOpenWindowsAutomatically = false
        let rules = #"[{"trigger":{"url-filter":"^https?:"},"action":{"type":"block"}}]"#
        let list = try await WKContentRuleListStore.default().compileContentRuleList(
            forIdentifier: "smidio-offline-v1", encodedContentRuleList: rules)
        guard let list else { throw Failure("Could not install offline policy") }
        config.userContentController.add(list)
        web = WKWebView(frame: CGRect(origin: .zero, size: settings.size), configuration: config)
        web.navigationDelegate = self
        web.setValue(false, forKey: "drawsBackground")
        web.underPageBackgroundColor = .clear
        web.load(URLRequest(url: URL(string: "explainer://source/index.html")!))
        let deadline = ContinuousClock.now + .seconds(15)
        while !ready {
            if let failure { throw failure }
            guard ContinuousClock.now < deadline else {
                throw Failure("Timed out loading index.html")
            }
            try await Task.sleep(for: .milliseconds(10))
        }
    }

    func close() {
        web?.stopLoading()
        web = nil
    }

    func frame(_ index: Int) async throws -> CGImage {
        let s = settings
        let args: [String: Any] = [
            "time": Double(index) / Double(s.fps),
            "progress": Double(index) / Double(max(1, s.frames - 1)),
            "duration": s.duration, "frame": index, "fps": s.fps, "width": s.width,
            "height": s.height,
        ]
        let script = """
            if (typeof window.render !== 'function') throw Error('Define window.render in index.html');
            const draw = async () => {
              await document.fonts.ready;
              await window.render(state);
              await Promise.all(Array.from(document.images, img => img.decode()));
              await document.fonts.ready;
              if (__issues.length) throw Error(__issues.join(', '));
            };
            await draw();
            return true;
            """
        do {
            // A JS timer cannot interrupt a synchronous loop. Keep the deadline in Swift.
            let shot = try await capture(script, args)
            if let failure { throw failure }
            guard let image = shot.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
                throw Failure("Empty snapshot")
            }
            return image
        } catch {
            throw Failure(
                "Frame \(index): \(error.localizedDescription) \((error as NSError).userInfo)")
        }
    }
    private func capture(_ script: String, _ args: [String: Any]) async throws -> NSImage {
        try await withCheckedThrowingContinuation { continuation in
            var pending: CheckedContinuation<NSImage, Error>? = continuation
            let timeout = Task { @MainActor in
                do { try await Task.sleep(for: .seconds(10)) } catch { return }
                pending?.resume(throwing: Failure("Frame timed out"))
                pending = nil
            }
            web.callAsyncJavaScript(script, arguments: ["state": args], in: nil, in: .page) {
                [weak self] result in
                guard pending != nil else { return }
                if case .failure(let error) = result {
                    timeout.cancel()
                    pending?.resume(throwing: error)
                    pending = nil
                    return
                }
                self?.web?.takeSnapshot(with: nil) { image, error in
                    timeout.cancel()
                    if let image {
                        pending?.resume(returning: image)
                    } else {
                        pending?.resume(throwing: error ?? Failure("Empty snapshot"))
                    }
                    pending = nil
                }
            }
        }
    }

}

@MainActor struct Encoder {
    let settings: Settings
    let writer: AVAssetWriter
    let input: AVAssetWriterInput
    let adaptor: AVAssetWriterInputPixelBufferAdaptor

    init(_ s: Settings, to url: URL) throws {
        settings = s
        writer = try AVAssetWriter(url: url, fileType: .mov)
        input = AVAssetWriterInput(
            mediaType: .video,
            outputSettings: [
                AVVideoColorPropertiesKey: [
                    AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2,
                    AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2,
                    AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2,
                ],
                AVVideoCodecKey: s.codec, AVVideoWidthKey: s.width, AVVideoHeightKey: s.height,
            ])
        adaptor = AVAssetWriterInputPixelBufferAdaptor(
            assetWriterInput: input,
            sourcePixelBufferAttributes: [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
                kCVPixelBufferWidthKey as String: s.width,
                kCVPixelBufferHeightKey as String: s.height,
            ])
        guard writer.canAdd(input) else { throw Failure("Unsupported encoder settings") }
        writer.add(input)
    }

    func write(_ scene: Scene) async throws {
        guard writer.startWriting() else { throw writer.error ?? Failure("Cannot start writer") }
        defer { if writer.status == .writing { writer.cancelWriting() } }
        writer.startSession(atSourceTime: .zero)
        for i in 0..<settings.frames {
            try Task.checkCancellation()
            let image = try await scene.frame(i)
            let deadline = ContinuousClock.now + .seconds(15)
            while !input.isReadyForMoreMediaData {
                guard writer.status == .writing, ContinuousClock.now < deadline else {
                    throw writer.error ?? Failure("Encoder stalled at frame \(i)")
                }
                try await Task.sleep(for: .milliseconds(5))
            }
            try autoreleasepool {
                var pixel: CVPixelBuffer?
                guard let pool = adaptor.pixelBufferPool,
                    CVPixelBufferPoolCreatePixelBuffer(nil, pool, &pixel) == 0, let pixel
                else {
                    throw Failure("Cannot allocate frame")
                }
                try draw(image, into: pixel)
                guard
                    adaptor.append(
                        pixel,
                        withPresentationTime: CMTime(
                            value: Int64(i), timescale: Int32(settings.fps)))
                else {
                    throw writer.error ?? Failure("Cannot encode frame \(i)")
                }
            }
        }
        writer.endSession(
            atSourceTime: CMTime(value: Int64(settings.frames), timescale: Int32(settings.fps)))
        input.markAsFinished()
        await writer.finishWriting()
        guard writer.status == .completed else { throw writer.error ?? Failure("Encoding failed") }
    }

    func draw(_ image: CGImage, into pixel: CVPixelBuffer) throws {
        CVPixelBufferLockBaseAddress(pixel, [])
        defer { CVPixelBufferUnlockBaseAddress(pixel, []) }
        let info =
            CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue
        guard
            let context = CGContext(
                data: CVPixelBufferGetBaseAddress(pixel), width: settings.width,
                height: settings.height,
                bitsPerComponent: 8, bytesPerRow: CVPixelBufferGetBytesPerRow(pixel),
                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: info)
        else {
            throw Failure("Cannot draw video frame")
        }
        paint(image, context, settings)
    }
}

func paint(_ image: CGImage, _ context: CGContext, _ settings: Settings) {
    let rect = CGRect(origin: .zero, size: settings.size)
    context.clear(rect)
    if !settings.transparent {
        context.setFillColor(gray: 1, alpha: 1)
        context.fill(rect)
    }
    context.draw(image, in: rect)
}
