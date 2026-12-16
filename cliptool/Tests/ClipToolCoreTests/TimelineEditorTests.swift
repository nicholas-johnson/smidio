import AVFoundation
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers
import XCTest

@testable import ClipToolCore

final class TimelineEditorTests: XCTestCase {
    func testJSONRoundTripUsesInAndOutKeys() throws {
        let timeline = Timeline(
            name: "Demo",
            preset: .youtube,
            video: [VideoClip(id: "c1", media: "media/intro.mp4", sourceIn: 0, sourceOut: 6)],
            overlay: [
                OverlayClip(
                    id: "o1",
                    media: "media/logo.png",
                    start: 1,
                    duration: 4,
                    x: 0.7,
                    y: 0.05,
                    width: 0.25,
                    height: 0.25
                ),
            ]
        )
        let data = try TimelineJSON.data(timeline)
        let json = String(decoding: data, as: UTF8.self)
        XCTAssertTrue(json.contains("\"in\""))
        XCTAssertTrue(json.contains("\"out\""))
        XCTAssertFalse(json.contains("sourceIn"))
        let decoded = try TimelineJSON.decode(data)
        XCTAssertEqual(decoded, timeline)
    }

    func testMagneticReorderTrimSplitAndOverlayClamp() async throws {
        let media = MemoryCatalog(items: [
            "media/a.mp4": .video(duration: 2, hasAudio: true),
            "media/b.mp4": .video(duration: 2, hasAudio: true),
            "media/c.mp4": .video(duration: 2, hasAudio: true),
            "media/logo.png": .image(width: 200, height: 100),
        ])
        var timeline = Timeline(name: "Cut", preset: .youtube)
        for name in ["media/a.mp4", "media/b.mp4", "media/c.mp4"] {
            _ = try await TimelineEditor.apply(
                .add(track: .video, media: name, sourceIn: 0, sourceOut: 1, duration: nil, index: nil, start: nil),
                to: &timeline,
                media: media
            )
        }
        XCTAssertEqual(timeline.video.map(\.id), ["c1", "c2", "c3"])
        let spans = timeline.spans().filter { $0.track == .video }
        XCTAssertEqual(spans.map(\.start), [0, 1, 2])
        XCTAssertEqual(spans.map(\.end), [1, 2, 3])

        _ = try await TimelineEditor.apply(.reorder(id: "c1", index: 2), to: &timeline, media: media)
        XCTAssertEqual(timeline.video.map(\.id), ["c2", "c3", "c1"])

        let split = try await TimelineEditor.apply(.split(id: "c3", at: 1.5), to: &timeline, media: media)
        XCTAssertEqual(split.createdIDs.count, 2)
        let left = try XCTUnwrap(timeline.video.first { $0.id == "c3" })
        let right = try XCTUnwrap(timeline.video.first { $0.id == split.createdIDs[1] })
        XCTAssertEqual(left.sourceOut, 0.5)
        XCTAssertEqual(right.sourceIn, 0.5)

        _ = try await TimelineEditor.apply(
            .trim(id: "c2", sourceIn: 0.02, sourceOut: nil, duration: nil),
            to: &timeline,
            media: media
        )
        XCTAssertEqual(timeline.video[0].sourceIn, Timebase.seconds(1, fps: 30))

        do {
            _ = try await TimelineEditor.apply(.split(id: "c3", at: 0), to: &timeline, media: media)
            XCTFail("A split on the boundary should fail.")
        } catch ClipToolError.splitNotInsideClip {
        }

        _ = try await TimelineEditor.apply(
            .add(track: .overlay, media: "media/logo.png", sourceIn: nil, sourceOut: nil, duration: 2, index: nil, start: 0),
            to: &timeline,
            media: media
        )
        _ = try await TimelineEditor.apply(
            .place(id: "o1", x: -0.2, y: 0.9, width: 0.5, height: 0.5),
            to: &timeline,
            media: media
        )
        XCTAssertEqual(timeline.overlay[0].x, 0)
        XCTAssertEqual(timeline.overlay[0].y, 0.5)
        XCTAssertEqual(timeline.overlay[0].width, 0.5)
        XCTAssertEqual(timeline.overlay[0].height, 0.5)

        _ = try await TimelineEditor.apply(
            .add(track: .overlay, media: "media/a.mp4", sourceIn: nil, sourceOut: nil, duration: nil, index: nil, start: nil),
            to: &timeline,
            media: media
        )
        XCTAssertTrue(timeline.overlay.last!.sound.muted)
        let id = timeline.overlay.last!.id
        _ = try await TimelineEditor.apply(.setSound(id: id, muted: false, gain: nil, slip: nil), to: &timeline, media: media)
        XCTAssertFalse(timeline.overlay.last!.sound.muted)
        _ = try await TimelineEditor.apply(.trim(id: id, sourceIn: 0.5, sourceOut: 1.5, duration: nil), to: &timeline, media: media)
        XCTAssertEqual(timeline.overlay.last?.duration, 1)
        XCTAssertEqual(try TimelineJSON.decode(TimelineJSON.data(timeline)), timeline)
    }

    func testDetachAudioFreesTheSoundFromThePicture() async throws {
        let media = MemoryCatalog(items: [
            "media/talk.mp4": .video(duration: 4, hasAudio: true),
            "media/silent.mp4": .video(duration: 2, hasAudio: false),
            "media/logo.png": .image(width: 20, height: 10),
        ])
        var timeline = Timeline(name: "Cut", preset: .youtube)
        _ = try await TimelineEditor.apply(
            .add(track: .video, media: "media/talk.mp4", sourceIn: 0, sourceOut: 2, duration: nil, index: nil, start: nil),
            to: &timeline,
            media: media
        )
        let detached = try await TimelineEditor.apply(.detachAudio(id: "c1"), to: &timeline, media: media)
        XCTAssertEqual(detached.createdIDs, ["a1"])
        XCTAssertFalse(timeline.video[0].attached)
        XCTAssertEqual(timeline.audio.map(\.id), ["a1"])
        XCTAssertEqual(timeline.audio[0].start, 0)
        XCTAssertEqual(timeline.audio[0].sourceIn, 0)
        XCTAssertEqual(timeline.audio[0].sourceOut, 2)
        XCTAssertEqual(timeline.span(id: "c1")?.start, 0)

        _ = try await TimelineEditor.apply(.shift(id: "a1", start: 0.5, duration: nil, lane: nil), to: &timeline, media: media)
        XCTAssertEqual(timeline.audio[0].start, 0.5)
        XCTAssertEqual(timeline.span(id: "c1")?.start, 0)
        XCTAssertEqual(timeline.duration, 2.5, accuracy: 0.001)

        _ = try await TimelineEditor.apply(
            .trim(id: "a1", sourceIn: 0.5, sourceOut: nil, duration: nil),
            to: &timeline,
            media: media
        )
        XCTAssertEqual(timeline.audio[0].sourceIn, 0.5)
        XCTAssertEqual(timeline.audio[0].start, 1)
        let audioEnd = try XCTUnwrap(timeline.span(id: "a1")).end
        XCTAssertEqual(audioEnd, 2.5, accuracy: 0.001)

        do {
            _ = try await TimelineEditor.apply(.detachAudio(id: "c1"), to: &timeline, media: media)
            XCTFail("Detaching twice should fail.")
        } catch ClipToolError.audioAlreadyDetached {
        }

        _ = try await TimelineEditor.apply(
            .add(track: .video, media: "media/silent.mp4", sourceIn: nil, sourceOut: nil, duration: 1, index: nil, start: nil),
            to: &timeline,
            media: media
        )
        do {
            _ = try await TimelineEditor.apply(.detachAudio(id: "c2"), to: &timeline, media: media)
            XCTFail("A silent clip has nothing to detach.")
        } catch ClipToolError.noAudio {
        }

        _ = try await TimelineEditor.apply(
            .add(track: .video, media: "media/logo.png", sourceIn: nil, sourceOut: 1, duration: nil, index: nil, start: nil),
            to: &timeline,
            media: media
        )
        let stillID = try XCTUnwrap(timeline.video.last?.id)
        do {
            _ = try await TimelineEditor.apply(.detachAudio(id: stillID), to: &timeline, media: media)
            XCTFail("A still has nothing to detach.")
        } catch ClipToolError.noAudio {
        }

        _ = try await TimelineEditor.apply(.remove(id: "a1"), to: &timeline, media: media)
        XCTAssertTrue(timeline.audio.isEmpty)
        XCTAssertFalse(timeline.video[0].attached)

        let data = try TimelineJSON.data(timeline)
        let decoded = try TimelineJSON.decode(data)
        XCTAssertEqual(decoded.video[0].attached, false)
        XCTAssertFalse(String(decoding: data, as: UTF8.self).contains("\"attached\" : true"))
    }

    func testSoundSlipLevelAndCuts() async throws {
        let media = MemoryCatalog(items: [
            "media/talk.mp4": .video(duration: 4, hasAudio: true),
            "media/mic.m4a": .audio(duration: 3),
            "media/silent.mp4": .video(duration: 2, hasAudio: false),
        ])
        var timeline = Timeline(name: "Cut", preset: .youtube)
        _ = try await TimelineEditor.apply(
            .add(track: .video, media: "media/talk.mp4", sourceIn: 0, sourceOut: 4, duration: nil, index: nil, start: nil),
            to: &timeline,
            media: media
        )
        _ = try await TimelineEditor.apply(
            .setSound(id: "c1", muted: false, gain: 0.5, slip: 0.5),
            to: &timeline,
            media: media
        )
        XCTAssertEqual(timeline.video[0].sound.gain, 0.5)
        XCTAssertEqual(timeline.video[0].sound.slip, 0.5)
        XCTAssertFalse(timeline.video[0].sound.muted)
        let saved = String(decoding: try TimelineJSON.data(timeline), as: UTF8.self)
        XCTAssertTrue(saved.contains("\"slip\""))
        let decoded = try TimelineJSON.decode(try TimelineJSON.data(timeline))
        XCTAssertEqual(decoded.video[0].sound, timeline.video[0].sound)

        _ = try await TimelineEditor.apply(
            .add(track: .audio, media: "media/mic.m4a", sourceIn: nil, sourceOut: nil, duration: nil, index: nil, start: 1),
            to: &timeline,
            media: media
        )
        XCTAssertEqual(timeline.audio.map(\.id), ["a1"])
        XCTAssertEqual(timeline.audio[0].start, 1)
        XCTAssertEqual(timeline.audio[0].sourceOut, 3)
        do {
            _ = try await TimelineEditor.apply(
                .setSound(id: "a1", muted: nil, gain: nil, slip: 0.2),
                to: &timeline,
                media: media
            )
            XCTFail("An audio clip is moved, not slipped.")
        } catch let error as ClipToolError {
            XCTAssertTrue(error.description.contains("audio lane"))
        }
        do {
            _ = try await TimelineEditor.apply(
                .add(track: .video, media: "media/mic.m4a", sourceIn: nil, sourceOut: nil, duration: nil, index: nil, start: nil),
                to: &timeline,
                media: media
            )
            XCTFail("A recording does not go on the picture lane.")
        } catch let error as ClipToolError {
            XCTAssertTrue(error.description.contains("audio track"))
        }

        var both = Timeline(name: "Both", preset: .youtube)
        _ = try await TimelineEditor.apply(
            .add(track: .video, media: "media/talk.mp4", sourceIn: 0, sourceOut: 4, duration: nil, index: nil, start: nil),
            to: &both,
            media: media
        )
        _ = try await TimelineEditor.apply(.cut(from: 1, to: 2, scope: .both), to: &both, media: media)
        XCTAssertEqual(both.video.count, 2)
        XCTAssertEqual(both.video[0].sourceOut, 1)
        XCTAssertEqual(both.video[1].sourceIn, 2)
        XCTAssertEqual(both.video[1].sourceOut, 4)
        XCTAssertEqual(both.span(id: "c2")?.start, 1)
        XCTAssertEqual(both.duration, 3, accuracy: 0.001)

        var sound = Timeline(name: "Sound", preset: .youtube)
        _ = try await TimelineEditor.apply(
            .add(track: .video, media: "media/talk.mp4", sourceIn: 0, sourceOut: 4, duration: nil, index: nil, start: nil),
            to: &sound,
            media: media
        )
        _ = try await TimelineEditor.apply(.cut(from: 1, to: 2, scope: .sound), to: &sound, media: media)
        XCTAssertEqual(sound.video.count, 3)
        XCTAssertEqual(sound.duration, 4, accuracy: 0.001)
        XCTAssertFalse(sound.video[0].sound.muted)
        XCTAssertTrue(sound.video[1].sound.muted)
        XCTAssertEqual(sound.video[1].sourceIn, 1)
        XCTAssertEqual(sound.video[1].sourceOut, 2)
        XCTAssertFalse(sound.video[2].sound.muted)

        var picture = Timeline(name: "Picture", preset: .youtube)
        _ = try await TimelineEditor.apply(
            .add(track: .video, media: "media/talk.mp4", sourceIn: 0, sourceOut: 4, duration: nil, index: nil, start: nil),
            to: &picture,
            media: media
        )
        _ = try await TimelineEditor.apply(.cut(from: 1, to: 2, scope: .picture), to: &picture, media: media)
        XCTAssertEqual(picture.video.count, 2)
        XCTAssertFalse(picture.video[0].attached)
        XCTAssertEqual(picture.audio.count, 1)
        XCTAssertEqual(picture.audio[0].start, 0)
        XCTAssertEqual(picture.audio[0].sourceIn, 0)
        XCTAssertEqual(picture.audio[0].sourceOut, 4)
        XCTAssertEqual(picture.duration, 4, accuracy: 0.001)
        XCTAssertEqual(picture.spans().filter { $0.track == .video }.map(\.end).max(), 3)
    }

    func testAdditionalOverlayLanes() async throws {
        let media = MemoryCatalog(items: [
            "media/logo.png": .image(width: 200, height: 100),
        ])
        var timeline = Timeline(name: "Cut", preset: .youtube)
        _ = try await TimelineEditor.apply(
            .add(track: .overlay, media: "media/logo.png", sourceIn: nil, sourceOut: nil, duration: 2, index: nil, start: 0),
            to: &timeline,
            media: media
        )
        _ = try await TimelineEditor.apply(
            .add(track: .overlay, media: "media/logo.png", sourceIn: nil, sourceOut: nil, duration: 2, index: nil, start: 0),
            to: &timeline,
            media: media
        )
        XCTAssertEqual(timeline.overlay.map(\.id), ["o1", "o2"])
        XCTAssertEqual(timeline.overlay.map(\.lane), [0, 1])
        XCTAssertEqual(timeline.overlayLanes, 2)
        XCTAssertGreaterThan(timeline.overlay[1].y, timeline.overlay[0].y)

        _ = try await TimelineEditor.apply(.addOverlayLane, to: &timeline, media: media)
        XCTAssertEqual(timeline.overlayLanes, 3)
        _ = try await TimelineEditor.apply(
            .shift(id: "o2", start: 0, duration: nil, lane: 2),
            to: &timeline,
            media: media
        )
        _ = try await TimelineEditor.apply(.removeOverlayLane(1), to: &timeline, media: media)
        XCTAssertEqual(timeline.overlayLanes, 2)
        XCTAssertEqual(timeline.overlay.first { $0.id == "o2" }?.lane, 1)

        do {
            _ = try await TimelineEditor.apply(.removeOverlayLane(0), to: &timeline, media: media)
            XCTFail("An overlay track keeps its clips.")
        } catch {}

        let decoded = try TimelineJSON.decode(try TimelineJSON.data(timeline))
        XCTAssertEqual(decoded.overlayLanes, timeline.overlayLanes)
        XCTAssertEqual(decoded.overlay.map(\.lane), timeline.overlay.map(\.lane))
    }

    func testLegacyOverlayHasOneLane() throws {
        let json = """
        {"version":1,"name":"Main","preset":"youtube","video":[],"overlay":[{"id":"o1","media":"media/logo.png","start":0,"duration":2,"x":0.1,"y":0.2,"width":0.3,"height":0.3}]}
        """
        let timeline = try TimelineJSON.decode(Data(json.utf8))
        XCTAssertEqual(timeline.overlay[0].lane, 0)
        XCTAssertEqual(timeline.overlayLanes, 1)

        let stacked = """
        {"version":1,"name":"Main","preset":"youtube","overlay":[{"id":"o1","media":"media/a.png","start":0,"duration":1,"x":0,"y":0,"width":0.2,"height":0.2,"lane":2}]}
        """
        let grown = try TimelineJSON.decode(Data(stacked.utf8))
        XCTAssertEqual(grown.overlay[0].lane, 2)
        XCTAssertEqual(grown.overlayLanes, 3)
    }

    func testFitTransformLetterboxesAndFillCrops() {
        let fit = VideoFit.transform(
            naturalSize: CGSize(width: 320, height: 240),
            preferred: .identity,
            renderSize: CGSize(width: 1920, height: 1080),
            mode: .fit
        )
        let origin = CGPoint.zero.applying(fit)
        XCTAssertEqual(origin.x, 240, accuracy: 0.5)
        XCTAssertEqual(origin.y, 0, accuracy: 0.5)
        let far = CGPoint(x: 320, y: 240).applying(fit)
        XCTAssertEqual(far.x, 1680, accuracy: 0.5)
        XCTAssertEqual(far.y, 1080, accuracy: 0.5)

        let fill = VideoFit.transform(
            naturalSize: CGSize(width: 320, height: 240),
            preferred: .identity,
            renderSize: CGSize(width: 1920, height: 1080),
            mode: .fill
        )
        let fillOrigin = CGPoint.zero.applying(fill)
        XCTAssertEqual(fillOrigin.x, 0, accuracy: 0.5)
        XCTAssertEqual(fillOrigin.y, -180, accuracy: 0.5)
    }

    func testPortraitPreferredTransform() {
        let preferred = CGAffineTransform(a: 0, b: 1, c: -1, d: 0, tx: 1080, ty: 0)
        let transform = VideoFit.transform(
            naturalSize: CGSize(width: 1920, height: 1080),
            preferred: preferred,
            renderSize: CGSize(width: 1080, height: 1920),
            mode: .fill
        )
        let topLeft = CGPoint(x: 0, y: 1080).applying(transform)
        XCTAssertEqual(topLeft.x, 0, accuracy: 0.5)
        XCTAssertEqual(topLeft.y, 0, accuracy: 0.5)
    }

    func testProjectRoundTrip() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("clip-tool-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let project = try ProjectStore.create(at: root, preset: .shorts)
        let opened = try ProjectStore.open(at: root)
        XCTAssertEqual(opened.timeline.preset, .shorts)
        XCTAssertEqual(opened.timeline.name, project.timeline.name)
        XCTAssertThrowsError(try ProjectStore.create(at: root, preset: .youtube)) { error in
            guard case ClipToolError.projectExists = error else {
                return XCTFail("Expected an existing-project error.")
            }
        }
    }

    func testLegacyTimelineFileOpensAndMigrates() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("clip-tool-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let json = """
        {"version":1,"name":"Main","preset":"youtube","video":[],"overlay":[]}
        """
        try json.write(to: root.appendingPathComponent("timeline.json"), atomically: true, encoding: .utf8)
        let project = try ProjectStore.open(at: root)
        XCTAssertEqual(project.active, "Main")
        XCTAssertEqual(project.timeline.layout, .single)
        XCTAssertTrue(project.timeline.split.isEmpty)
        var copy = project
        _ = try ProjectStore.save(&copy)
        XCTAssertTrue(FileManager.default.fileExists(atPath: root.appendingPathComponent("project.json").path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.appendingPathComponent("timeline.json").path))
        let opened = try ProjectStore.open(at: root)
        XCTAssertEqual(opened.timeline.name, "Main")
    }

    func testTimelinesStaySeparate() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("clip-tool-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        var project = try ProjectStore.create(at: root, preset: .youtube)
        let original = project.active
        try ProjectStore.addTimeline(named: "Shorts", preset: .shorts, to: &project)
        XCTAssertEqual(project.active, "Shorts")
        XCTAssertEqual(project.timeline.preset.orientation, .portrait)
        _ = try await ProjectStore.apply(.setPreset(.tiktok), to: &project)
        try ProjectStore.activate(original, in: &project)
        XCTAssertEqual(project.timeline.preset, .youtube)
        XCTAssertEqual(project.timeline.preset.orientation, .landscape)
        try ProjectStore.activate("Shorts", in: &project)
        XCTAssertEqual(project.timeline.preset, .tiktok)
        let opened = try ProjectStore.open(at: root)
        XCTAssertEqual(opened.timelines.map(\.name), [original, "Shorts"])
        XCTAssertEqual(opened.active, "Shorts")
    }

    func testSplitScreenFollowsOrientation() async throws {
        let media = MemoryCatalog(items: ["media/a.mp4": .video(duration: 2, hasAudio: true)])
        var timeline = Timeline(name: "Cut", preset: .youtube)
        _ = try await TimelineEditor.apply(
            .add(track: .video, media: "media/a.mp4", sourceIn: nil, sourceOut: nil, duration: 1, index: nil, start: nil),
            to: &timeline,
            media: media
        )
        _ = try await TimelineEditor.apply(
            .add(track: .split, media: "media/a.mp4", sourceIn: nil, sourceOut: nil, duration: 2, index: nil, start: nil),
            to: &timeline,
            media: media
        )
        XCTAssertEqual(timeline.layout, .split)
        XCTAssertEqual(timeline.duration, 2, accuracy: 0.001)
        let sideBySide = Geometry.panes(layout: .split, canvas: Preset.youtube.pixelSize)
        XCTAssertEqual(sideBySide.primary, NormalizedRect(x: 0, y: 0, width: 0.5, height: 1))
        XCTAssertEqual(sideBySide.secondary, NormalizedRect(x: 0.5, y: 0, width: 0.5, height: 1))
        let stacked = Geometry.panes(layout: .split, canvas: Preset.shorts.pixelSize)
        XCTAssertEqual(stacked.primary, NormalizedRect(x: 0, y: 0, width: 1, height: 0.5))
        XCTAssertEqual(stacked.secondary, NormalizedRect(x: 0, y: 0.5, width: 1, height: 0.5))
        _ = try await TimelineEditor.apply(.setLayout(.single), to: &timeline, media: media)
        XCTAssertEqual(timeline.split.count, 1)
        XCTAssertEqual(timeline.duration, 1, accuracy: 0.001)
    }

    func testConnectWritesEachAssistantWithoutClobberingTheRest() throws {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent("clip-tool-home-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: home) }
        let launch = MCPLaunch(command: "/tmp/clip-tool-mcp", args: [])
        let claude = ClientConnect.configFile(for: .claude, home: home)
        try FileManager.default.createDirectory(at: claude.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(#"{"preferred":"dark","mcpServers":{"filesystem":{"command":"npx"}}}"#.utf8).write(to: claude)

        _ = try ClientConnect.install(launch: launch, for: .claude, home: home)
        let saved = try JSONSerialization.jsonObject(with: Data(contentsOf: claude)) as? [String: Any]
        XCTAssertEqual(saved?["preferred"] as? String, "dark")
        let servers = saved?["mcpServers"] as? [String: Any]
        XCTAssertNotNil(servers?["filesystem"])
        let server = servers?["clip-tool"] as? [String: Any]
        XCTAssertEqual(server?["command"] as? String, "/tmp/clip-tool-mcp")

        let broken = ClientConnect.configFile(for: .cursor, home: home)
        try FileManager.default.createDirectory(at: broken.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("{not json".utf8).write(to: broken)
        XCTAssertThrowsError(try ClientConnect.install(launch: launch, for: .cursor, home: home)) { error in
            XCTAssertTrue(String(describing: error).contains("left unchanged"))
        }
        XCTAssertEqual(try String(contentsOf: broken, encoding: .utf8), "{not json")

        let grok = """
        model = "grok"

        [mcp_servers.other]
        command = "other"
        """
        let grokFile = ClientConnect.configFile(for: .grok, home: home)
        try FileManager.default.createDirectory(at: grokFile.deletingLastPathComponent(), withIntermediateDirectories: true)
        try grok.write(to: grokFile, atomically: true, encoding: .utf8)
        _ = try ClientConnect.install(launch: MCPLaunch(command: "/bin/old", args: ["a"]), for: .grok, home: home)
        _ = try ClientConnect.install(launch: launch, for: .grok, home: home)
        let toml = try String(contentsOf: grokFile, encoding: .utf8)
        XCTAssertEqual(toml.components(separatedBy: "[mcp_servers.clip-tool]").count - 1, 1)
        XCTAssertTrue(toml.contains("[mcp_servers.other]"))
        XCTAssertTrue(toml.contains("model = \"grok\""))
        XCTAssertTrue(toml.contains("command = \"/tmp/clip-tool-mcp\""))
        XCTAssertFalse(toml.contains("/bin/old"))
        XCTAssertTrue(ClientConnect.isInstalled(.grok, home: home))
        XCTAssertFalse(ClientConnect.isInstalled(.chatgpt, home: home))
    }
}

@MainActor
final class ExportTests: XCTestCase {
    func testStillThenVideoKeepsAudioInPlace() async throws {
        let scratch = try makeScratch()
        defer { try? FileManager.default.removeItem(at: scratch) }
        var project = try ProjectStore.create(at: scratch.appendingPathComponent("Edit"), preset: .youtube)
        let movie = scratch.appendingPathComponent("tone.mov")
        let image = scratch.appendingPathComponent("slide.png")
        try await SolidMovie.write(
            url: movie,
            size: CGSize(width: 320, height: 240),
            seconds: 1,
            fps: 30,
            red: 0,
            green: 1,
            blue: 0,
            audio: true
        )
        try writePNG(image, red: 1, green: 0, blue: 0)
        let videoMedia = try ProjectStore.importMedia(from: movie, into: project)
        let imageMedia = try ProjectStore.importMedia(from: image, into: project)
        _ = try await ProjectStore.apply(
            .add(track: .video, media: imageMedia, sourceIn: nil, sourceOut: 2, duration: nil, index: nil, start: nil),
            to: &project
        )
        _ = try await ProjectStore.apply(
            .add(track: .video, media: videoMedia, sourceIn: nil, sourceOut: nil, duration: nil, index: nil, start: nil),
            to: &project
        )
        let build = try await CompositionBuilder.build(project)
        let audio = try XCTUnwrap(build.composition.tracks(withMediaType: .audio).first)
        let spoken = audio.segments.first { abs($0.timeMapping.target.duration.seconds - 1) < 0.2 }
        XCTAssertEqual(spoken?.timeMapping.target.start.seconds ?? -1, 2, accuracy: 0.15)
        XCTAssertEqual(build.duration, 3, accuracy: 0.05)
        XCTAssertEqual(build.stills.first?.role, .base)
    }

    func testDetachedAudioCanSlideWithoutThePicture() async throws {
        let scratch = try makeScratch()
        defer { try? FileManager.default.removeItem(at: scratch) }
        var project = try ProjectStore.create(at: scratch.appendingPathComponent("Edit"), preset: .youtube)
        let movie = scratch.appendingPathComponent("tone.mov")
        try await SolidMovie.write(
            url: movie,
            size: CGSize(width: 320, height: 240),
            seconds: 1,
            fps: 30,
            red: 0,
            green: 1,
            blue: 0,
            audio: true
        )
        let videoMedia = try ProjectStore.importMedia(from: movie, into: project)
        _ = try await ProjectStore.apply(
            .add(track: .video, media: videoMedia, sourceIn: nil, sourceOut: nil, duration: nil, index: nil, start: nil),
            to: &project
        )
        let detached = try await ProjectStore.apply(.detachAudio(id: "c1"), to: &project)
        XCTAssertEqual(detached.createdIDs, ["a1"])
        _ = try await ProjectStore.apply(.shift(id: "a1", start: 0.5, duration: nil, lane: nil), to: &project)
        let build = try await CompositionBuilder.build(project)
        let tracks = build.composition.tracks(withMediaType: .audio)
        XCTAssertEqual(tracks.count, 1)
        let name = URL(fileURLWithPath: videoMedia).lastPathComponent
        let spoken = tracks[0].segments.first { $0.sourceURL?.lastPathComponent == name }
        XCTAssertEqual(spoken?.timeMapping.target.start.seconds ?? -1, 0.5, accuracy: 0.05)
        let picture = try XCTUnwrap(build.composition.tracks(withMediaType: .video).first)
        let frame = picture.segments.first { !$0.isEmpty }
        XCTAssertEqual(frame?.timeMapping.target.start.seconds ?? -1, 0, accuracy: 0.05)
        XCTAssertEqual(build.duration, 1.5, accuracy: 0.05)
    }

    func testSlipDelaysAttachedSoundAndMuteSilencesIt() async throws {
        let scratch = try makeScratch()
        defer { try? FileManager.default.removeItem(at: scratch) }
        var project = try ProjectStore.create(at: scratch.appendingPathComponent("Edit"), preset: .youtube)
        let movie = scratch.appendingPathComponent("tone.mov")
        try await SolidMovie.write(
            url: movie,
            size: CGSize(width: 320, height: 240),
            seconds: 1,
            fps: 30,
            red: 0,
            green: 1,
            blue: 0,
            audio: true
        )
        let videoMedia = try ProjectStore.importMedia(from: movie, into: project)
        _ = try await ProjectStore.apply(
            .add(track: .video, media: videoMedia, sourceIn: nil, sourceOut: nil, duration: nil, index: nil, start: nil),
            to: &project
        )
        _ = try await ProjectStore.apply(.setSound(id: "c1", muted: nil, gain: 0.5, slip: 0.5), to: &project)
        let slipped = try await CompositionBuilder.build(project)
        let name = URL(fileURLWithPath: videoMedia).lastPathComponent
        let track = try XCTUnwrap(slipped.composition.tracks(withMediaType: .audio).first)
        let spoken = track.segments.first { $0.sourceURL?.lastPathComponent == name }
        XCTAssertEqual(spoken?.timeMapping.target.start.seconds ?? -1, 0.5, accuracy: 0.05)
        let picture = try XCTUnwrap(slipped.composition.tracks(withMediaType: .video).first?.segments.first { !$0.isEmpty })
        XCTAssertEqual(picture.timeMapping.target.start.seconds, 0, accuracy: 0.05)
        var startVolume: Float = 0
        var endVolume: Float = 0
        var ramp = CMTimeRange()
        let params = try XCTUnwrap(slipped.audioMix?.inputParameters.first)
        XCTAssertTrue(
            params.getVolumeRamp(
                for: CMTime(seconds: 0.6, preferredTimescale: 600),
                startVolume: &startVolume,
                endVolume: &endVolume,
                timeRange: &ramp
            )
        )
        XCTAssertEqual(startVolume, 0.5, accuracy: 0.02)

        _ = try await ProjectStore.apply(.setSound(id: "c1", muted: true, gain: nil, slip: nil), to: &project)
        let muted = try await CompositionBuilder.build(project)
        XCTAssertTrue(muted.composition.tracks(withMediaType: .audio).isEmpty)
    }

    func testExportBakesTheOverlayIntoTheTopLeft() async throws {
        let scratch = try makeScratch()
        defer { try? FileManager.default.removeItem(at: scratch) }
        var project = try ProjectStore.create(at: scratch.appendingPathComponent("Cut"), preset: .youtube)
        let movie = scratch.appendingPathComponent("green.mov")
        let image = scratch.appendingPathComponent("red.png")
        try await SolidMovie.write(
            url: movie,
            size: CGSize(width: 320, height: 240),
            seconds: 1,
            fps: 30,
            red: 0,
            green: 1,
            blue: 0,
            audio: false
        )
        try writePNG(image, red: 1, green: 0, blue: 0)
        let videoMedia = try ProjectStore.importMedia(from: movie, into: project)
        let imageMedia = try ProjectStore.importMedia(from: image, into: project)
        _ = try await ProjectStore.apply(
            .add(track: .video, media: videoMedia, sourceIn: nil, sourceOut: nil, duration: nil, index: nil, start: nil),
            to: &project
        )
        let added = try await ProjectStore.apply(
            .add(track: .overlay, media: imageMedia, sourceIn: nil, sourceOut: nil, duration: 0.5, index: nil, start: 0.5),
            to: &project
        )
        let overlayID = try XCTUnwrap(added.createdIDs.first)
        _ = try await ProjectStore.apply(
            .place(id: overlayID, x: 0, y: 0, width: 0.25, height: 0.25),
            to: &project
        )
        let output = try await Exporter.export(project: project)
        let asset = AVURLAsset(url: output)
        let duration = try await asset.load(.duration).seconds
        XCTAssertEqual(duration, 1, accuracy: 0.15)
        let tracks = try await asset.loadTracks(withMediaType: .video)
        let track = try XCTUnwrap(tracks.first)
        let natural = try await track.load(.naturalSize)
        let transform = try await track.load(.preferredTransform)
        let fitted = CGRect(origin: .zero, size: natural).applying(transform)
        XCTAssertEqual(abs(fitted.width), 1920, accuracy: 4)
        XCTAssertEqual(abs(fitted.height), 1080, accuracy: 4)

        let early = try await frame(asset, at: 6)
        let late = try await frame(asset, at: 24)
        let corner = sample(late, xFraction: 0.05, yFraction: 0.05)
        let center = sample(early, xFraction: 0.5, yFraction: 0.5)
        let report = describe(early, label: "early") + " || " + describe(late, label: "late")
        XCTAssertGreaterThan(corner.r, 180, "Top-left of the late frame should be the red overlay. \(report)")
        XCTAssertLessThan(corner.g, 80, report)
        XCTAssertGreaterThan(center.g, 150, "The base video should stay green before the overlay starts. \(report)")
        XCTAssertLessThan(center.r, 80, report)
        let earlyCorner = sample(early, xFraction: 0.05, yFraction: 0.05)
        XCTAssertLessThan(earlyCorner.r, 80, "The overlay should not be visible yet. \(report)")
    }

    func testMovieBetweenImageLanes() async throws {
        let scratch = try makeScratch()
        defer { try? FileManager.default.removeItem(at: scratch) }
        var project = try ProjectStore.create(at: scratch.appendingPathComponent("Mixed"), preset: .youtube)
        let movie = project.root.appendingPathComponent("media/green.mov")
        try await SolidMovie.write(url: movie, size: CGSize(width: 320, height: 180), seconds: 1,
            fps: 30, red: 0, green: 1, blue: 0, audio: true)
        try writePNG(project.root.appendingPathComponent("media/red.png"), red: 1, green: 0, blue: 0)
        for (i, name) in ["red.png", "green.mov", "red.png"].enumerated() {
            let result = try await ProjectStore.apply(.add(track: .overlay, media: "media/" + name,
                sourceIn: nil, sourceOut: nil, duration: 1, index: i, start: 0), to: &project)
            _ = try await ProjectStore.apply(.place(id: result.createdIDs[0], x: 0, y: 0,
                width: [1, 0.7, 0.3][i], height: 1), to: &project)
        }
        let muted = try await CompositionBuilder.build(project)
        XCTAssertTrue(muted.composition.tracks.filter { $0.mediaType == .audio }.isEmpty)
        _ = try await ProjectStore.apply(.setSound(id: "o2", muted: false, gain: nil, slip: nil), to: &project)
        let build = try await CompositionBuilder.build(project)
        XCTAssertEqual(build.composition.tracks.filter { $0.mediaType == .audio }.count, 1)
        let url = try await Exporter.export(project: project)
        let image = try await frame(AVURLAsset(url: url), at: 10)
        XCTAssertGreaterThan(sample(image, xFraction: 0.1, yFraction: 0.5).r, 150)
        XCTAssertGreaterThan(sample(image, xFraction: 0.5, yFraction: 0.5).g, 150)
        XCTAssertGreaterThan(sample(image, xFraction: 0.9, yFraction: 0.5).r, 150)
    }

    func testHigherOverlayLaneStacksInFront() async throws {
        let scratch = try makeScratch()
        defer { try? FileManager.default.removeItem(at: scratch) }
        var project = try ProjectStore.create(at: scratch.appendingPathComponent("Cut"), preset: .youtube)
        let movie = scratch.appendingPathComponent("green.mov")
        let image = scratch.appendingPathComponent("red.png")
        try await SolidMovie.write(
            url: movie,
            size: CGSize(width: 320, height: 240),
            seconds: 1,
            fps: 30,
            red: 0,
            green: 1,
            blue: 0,
            audio: false
        )
        try writePNG(image, red: 1, green: 0, blue: 0)
        let videoMedia = try ProjectStore.importMedia(from: movie, into: project)
        let imageMedia = try ProjectStore.importMedia(from: image, into: project)
        _ = try await ProjectStore.apply(
            .add(track: .video, media: videoMedia, sourceIn: nil, sourceOut: nil, duration: nil, index: nil, start: nil),
            to: &project
        )
        _ = try await ProjectStore.apply(
            .add(track: .overlay, media: imageMedia, sourceIn: nil, sourceOut: nil, duration: 1, index: 0, start: 0),
            to: &project
        )
        _ = try await ProjectStore.apply(
            .add(track: .overlay, media: imageMedia, sourceIn: nil, sourceOut: nil, duration: 1, index: 1, start: 0),
            to: &project
        )
        let build = try await CompositionBuilder.build(project)
        let overlays = build.stills.filter { $0.role == .overlay }
        XCTAssertEqual(overlays.map(\.lane), [0, 1])
        XCTAssertEqual(project.timeline.overlayLanes, 2)
    }

    func testSplitScreenExportMatchesOrientation() async throws {
        try await assertSplit(
            preset: .youtube,
            primary: (0.25, 0.5),
            secondary: (0.75, 0.5)
        )
        try await assertSplit(
            preset: .shorts,
            primary: (0.5, 0.25),
            secondary: (0.5, 0.75)
        )
    }

    private func assertSplit(
        preset: Preset,
        primary: (Double, Double),
        secondary: (Double, Double)
    ) async throws {
        let scratch = try makeScratch()
        defer { try? FileManager.default.removeItem(at: scratch) }
        var project = try ProjectStore.create(at: scratch.appendingPathComponent("Split"), preset: preset)
        let movie = scratch.appendingPathComponent("green.mov")
        let image = scratch.appendingPathComponent("red.png")
        try await SolidMovie.write(
            url: movie,
            size: CGSize(width: 320, height: 240),
            seconds: 1,
            fps: 30,
            red: 0,
            green: 1,
            blue: 0,
            audio: false
        )
        try writePNG(image, red: 1, green: 0, blue: 0)
        let videoMedia = try ProjectStore.importMedia(from: movie, into: project)
        let imageMedia = try ProjectStore.importMedia(from: image, into: project)
        _ = try await ProjectStore.apply(
            .add(track: .video, media: videoMedia, sourceIn: nil, sourceOut: nil, duration: nil, index: nil, start: nil),
            to: &project
        )
        _ = try await ProjectStore.apply(
            .add(track: .split, media: imageMedia, sourceIn: nil, sourceOut: nil, duration: 1, index: nil, start: nil),
            to: &project
        )
        let build = try await CompositionBuilder.build(project)
        let pane = build.stills.first { $0.role == .base }
        if preset.orientation == .landscape {
            XCTAssertEqual(pane?.rect.x ?? -1, 0.5, accuracy: 0.001)
        } else {
            XCTAssertEqual(pane?.rect.y ?? -1, 0.5, accuracy: 0.001)
        }
        let output = try await Exporter.export(project: project)
        let asset = AVURLAsset(url: output)
        let picture = try await frame(asset, at: 6)
        let left = sample(picture, xFraction: primary.0, yFraction: primary.1)
        let right = sample(picture, xFraction: secondary.0, yFraction: secondary.1)
        let report = describe(picture, label: preset.rawValue)
        XCTAssertGreaterThan(left.g, 150, "The first pane should stay green. \(report)")
        XCTAssertLessThan(left.r, 80, report)
        XCTAssertGreaterThan(right.r, 180, "The second pane should be the red still. \(report)")
        XCTAssertLessThan(right.g, 80, report)
    }

    private func makeScratch() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("clip-tool-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private func writePNG(_ url: URL, red: CGFloat, green: CGFloat, blue: CGFloat) throws {
        guard let context = CGContext(
            data: nil,
            width: 80,
            height: 80,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            XCTFail("Could not create an image context.")
            return
        }
        context.setFillColor(CGColor(red: red, green: green, blue: blue, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 80, height: 80))
        let image = try XCTUnwrap(context.makeImage())
        let dest = try XCTUnwrap(CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(dest, image, nil)
        XCTAssertTrue(CGImageDestinationFinalize(dest))
    }

    private func frame(_ asset: AVAsset, at frameIndex: Int) async throws -> CGImage {
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = .zero
        let result = try await generator.image(at: CMTime(value: CMTimeValue(frameIndex), timescale: 30))
        return result.image
    }

    private func describe(_ image: CGImage, label: String) -> String {
        let spots = [(0.05, 0.05), (0.05, 0.95), (0.5, 0.5), (0.9, 0.05)]
        return spots.map { spot in
            let color = sample(image, xFraction: spot.0, yFraction: spot.1)
            return String(format: "%@ %.2f,%.2f rgb %d %d %d", label, spot.0, spot.1, color.r, color.g, color.b)
        }.joined(separator: " | ")
    }

    private func sample(_ image: CGImage, xFraction: Double, yFraction: Double) -> (r: UInt8, g: UInt8, b: UInt8) {
        guard let data = image.dataProvider?.data, let ptr = CFDataGetBytePtr(data) else { return (0, 0, 0) }
        let channels = max(image.bitsPerPixel / 8, 4)
        let x = min(image.width - 1, max(0, Int(Double(image.width) * xFraction)))
        let y = min(image.height - 1, max(0, Int(Double(image.height) * yFraction)))
        let index = y * image.bytesPerRow + x * channels
        // AVAssetImageGenerator returns little-endian BGRA.
        return (ptr[index + 2], ptr[index + 1], ptr[index])
    }
}

private struct MemoryCatalog: MediaCatalog {
    var items: [String: MediaKind]

    func kind(of relativePath: String) async throws -> MediaKind {
        guard let kind = items[relativePath] else { throw ClipToolError.mediaNotFound(relativePath) }
        return kind
    }
}
