import CoreGraphics
import ImageIO
import UniformTypeIdentifiers
import XCTest

@testable import ClipToolCore
@testable import clip_tool_mcp

final class SplitScreenToolTests: XCTestCase {
    func testLayoutSetMovesTheSplitAndReportsItsTiming() async throws {
        let scratch = FileManager.default.temporaryDirectory.appendingPathComponent("clip-tool-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: scratch) }
        let directory = scratch.appendingPathComponent("Cut").path
        let server = MCPServer()

        let created = await call(server, "project_create", ["directory": directory])
        XCTAssertFalse(try isError(created))
        let image = scratch.appendingPathComponent("slide.png")
        try writePNG(image)
        let imported = await call(server, "import_media", ["project": directory, "file": image.path])
        let media = try XCTUnwrap(try json(imported)["media"] as? String)
        let main = await call(server, "clips_add", ["project": directory, "track": "video", "media": media, "duration": 6])
        XCTAssertFalse(try isError(main))
        let second = await call(server, "clips_add", ["project": directory, "track": "split", "media": media, "duration": 2])
        XCTAssertFalse(try isError(second))
        let before = try json(second)
        XCTAssertEqual(before["layout"] as? String, "split")
        XCTAssertEqual(before["splitStart"] as? Double, 0)
        XCTAssertEqual(before["splitTransition"] as? Double, 0.4)

        let moved = await call(server, "layout_set", [
            "project": directory,
            "layout": "split",
            "start": 2,
            "transition": 0.5,
        ])
        XCTAssertFalse(try isError(moved))
        let result = try json(moved)
        XCTAssertEqual(result["splitStart"] as? Double, 2)
        XCTAssertEqual(result["splitTransition"] as? Double, 0.5)
        let spans = try XCTUnwrap(result["spans"] as? [[String: Any]])
        let lane = try XCTUnwrap(spans.first { $0["track"] as? String == "split" })
        XCTAssertEqual(lane["start"] as? Double, 2)
        XCTAssertEqual(lane["end"] as? Double, 4)

        let saved = try ProjectStore.open(at: URL(fileURLWithPath: directory, isDirectory: true))
        XCTAssertEqual(saved.timeline.splitWindow, SplitWindow(start: 60, end: 120, entrance: 15, exit: 15))

        // Leaving the timing out keeps it.
        let kept = await call(server, "layout_set", ["project": directory, "layout": "split"])
        XCTAssertEqual(try json(kept)["splitStart"] as? Double, 2)
        XCTAssertEqual(try json(kept)["splitTransition"] as? Double, 0.5)

        // A bad time fails the whole call, layout included.
        let bad = await call(server, "layout_set", ["project": directory, "layout": "single", "start": "soon"])
        XCTAssertTrue(try isError(bad))
        XCTAssertTrue(try text(bad).contains("start"))
        let after = try ProjectStore.open(at: URL(fileURLWithPath: directory, isDirectory: true))
        XCTAssertEqual(after.timeline.layout, .split)
    }

    func testTheToolsSayWhenTheScreenIsSplit() async throws {
        let server = MCPServer()
        let reply = await server.response(for: ["id": 1, "method": "tools/list"])
        let result = try XCTUnwrap(reply?["result"] as? [String: Any])
        let tools = try XCTUnwrap(result["tools"] as? [[String: Any]])
        let layout = try XCTUnwrap(tools.first { $0["name"] as? String == "layout_set" })
        let rule = "The screen is split exactly while the split track has clips"
        XCTAssertTrue((layout["description"] as? String)?.contains(rule) == true)
        let schema = try XCTUnwrap(layout["inputSchema"] as? [String: Any])
        let properties = try XCTUnwrap(schema["properties"] as? [String: Any])
        XCTAssertNotNil(properties["start"])
        XCTAssertNotNil(properties["transition"])
        XCTAssertEqual(schema["required"] as? [String], ["project", "layout"])
        let add = try XCTUnwrap(tools.first { $0["name"] as? String == "clips_add" })
        XCTAssertTrue((add["description"] as? String)?.contains(rule) == true)
    }

    private func call(_ server: MCPServer, _ name: String, _ arguments: [String: Any]) async -> [String: Any]? {
        await server.response(for: [
            "id": 1,
            "method": "tools/call",
            "params": ["name": name, "arguments": arguments],
        ])
    }

    private func isError(_ reply: [String: Any]?) throws -> Bool {
        let result = try XCTUnwrap(reply?["result"] as? [String: Any])
        return try XCTUnwrap(result["isError"] as? Bool)
    }

    private func text(_ reply: [String: Any]?) throws -> String {
        let result = try XCTUnwrap(reply?["result"] as? [String: Any])
        let content = try XCTUnwrap(result["content"] as? [[String: Any]])
        return try XCTUnwrap(content.first?["text"] as? String)
    }

    private func json(_ reply: [String: Any]?) throws -> [String: Any] {
        let data = Data(try text(reply).utf8)
        return try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    private func writePNG(_ url: URL) throws {
        let context = try XCTUnwrap(CGContext(
            data: nil,
            width: 20,
            height: 20,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        context.setFillColor(CGColor(red: 1, green: 0, blue: 0, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 20, height: 20))
        let image = try XCTUnwrap(context.makeImage())
        let dest = try XCTUnwrap(CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(dest, image, nil)
        XCTAssertTrue(CGImageDestinationFinalize(dest))
    }
}
