import ClipToolCore
import WebKit

@MainActor final class WebFrames {
    let view: WKWebView

    init(html: String, size: CGSize, base: URL) async throws {
        _ = NSApplication.shared
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        view = WKWebView(frame: CGRect(origin: .zero, size: size), configuration: config)
        view.setValue(false, forKey: "drawsBackground")
        let file = base.appendingPathComponent(UUID().uuidString + ".html")
        try html.write(to: file, atomically: true, encoding: .utf8)
        defer { try? FileManager.default.removeItem(at: file) }
        view.loadFileURL(file, allowingReadAccessTo: base)
        for _ in 0..<500 {
            if !view.isLoading,
                (try? await view.evaluateJavaScript("typeof drawFrame === 'function'")) as? Bool == true
            {
                return
            }
            try await Task.sleep(nanoseconds: 20_000_000)
        }
        throw ClipToolError.io("WebKit could not load the caption page")
    }

    func frame(_ time: Double) async throws -> CGImage {
        _ = try await view.callAsyncJavaScript(
            "drawFrame(t); await document.fonts.ready; return true",
            arguments: ["t": time], in: nil, contentWorld: .page)
        // WebKit's snapshot width is measured in points. Request one pixel per CSS pixel.
        let config = WKSnapshotConfiguration()
        let scale = view.window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 1
        config.snapshotWidth = NSNumber(value: Double(view.bounds.width / scale))
        let snapshot = try await view.takeSnapshot(configuration: config)
        guard let image = snapshot.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
            throw ClipToolError.io("Empty WebKit frame")
        }
        let size = view.bounds.size
        if image.width == Int(size.width), image.height == Int(size.height) { return image }
        guard
            let context = CGContext(
                data: nil, width: Int(size.width), height: Int(size.height),
                bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { throw ClipToolError.io("Cannot resize snapshot") }
        context.draw(image, in: view.bounds)
        guard let resized = context.makeImage() else { throw ClipToolError.io("Empty snapshot") }
        return resized
    }
}
