import CoreGraphics
import ImageIO
import UniformTypeIdentifiers
import XCTest

@testable import ClipToolCore
@testable import clip_tool_mcp

final class MCPServerTests: XCTestCase {
    func testContentLengthIsCaseInsensitive() throws {
        XCTAssertEqual(try MCPServer.contentLength(in: "Content-Length: 18\r\n\r\n"), 18)
        XCTAssertEqual(try MCPServer.contentLength(in: "content-length: 0\r\nHost: x\r\n\r\n"), 0)
        XCTAssertThrowsError(try MCPServer.contentLength(in: "Host: x\r\n\r\n"))
        XCTAssertThrowsError(try MCPServer.contentLength(in: "Content-Length: no\r\n\r\n"))
    }

    func testNotificationsGetNoReplyAndUnknownMethodsFail() async {
        let server = MCPServer()
        let notice = await server.response(for: ["method": "notifications/initialized"])
        XCTAssertNil(notice)
        let nullID = await server.response(for: ["id": NSNull(), "method": "ping"])
        XCTAssertNil(nullID)

        let missing = await server.response(for: ["id": 4, "method": "resources/list"])
        let error = missing?["error"] as? [String: Any]
        XCTAssertEqual(error?["code"] as? Int, -32601)
        XCTAssertTrue((error?["message"] as? String)?.contains("resources/list") == true)
    }

    func testInitializeKeepsASupportedProtocolVersion() async {
        let server = MCPServer()
        let current = await server.response(for: [
            "id": 1,
            "method": "initialize",
            "params": ["protocolVersion": "2025-06-18"],
        ])
        let result = current?["result"] as? [String: Any]
        XCTAssertEqual(result?["protocolVersion"] as? String, "2025-06-18")
        let info = result?["serverInfo"] as? [String: Any]
        XCTAssertEqual(info?["name"] as? String, "clip-tool")

        let unknown = await server.response(for: [
            "id": 2,
            "method": "initialize",
            "params": ["protocolVersion": "1999-01-01"],
        ])
        let fallback = unknown?["result"] as? [String: Any]
        XCTAssertEqual(fallback?["protocolVersion"] as? String, "2024-11-05")
    }

    func testToolListNamesTheEditor() async {
        let server = MCPServer()
        let reply = await server.response(for: ["id": 1, "method": "tools/list"])
        let result = reply?["result"] as? [String: Any]
        let tools = result?["tools"] as? [[String: Any]] ?? []
        let names = Set(tools.compactMap { $0["name"] as? String })
        XCTAssertTrue(names.isSuperset(of: [
            "project_create",
            "clips_add",
            "clips_detach",
            "transcript",
            "screenshots",
            "export",
        ]))
    }

    func testAToolCallCreatesAProjectAndPlacesAnOverlay() async throws {
        let scratch = FileManager.default.temporaryDirectory.appendingPathComponent("clip-tool-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: scratch) }
        let directory = scratch.appendingPathComponent("Cut").path
        let server = MCPServer()

        let created = await server.response(for: [
            "id": 1,
            "method": "tools/call",
            "params": [
                "name": "project_create",
                "arguments": ["directory": directory, "preset": "shorts"],
            ],
        ])
        let createdText = try text(created)
        XCTAssertFalse(try isError(created))
        XCTAssertTrue(createdText.contains("\"orientation\" : \"portrait\""))

        let image = scratch.appendingPathComponent("logo.png")
        try writePNG(image)
        let imported = await server.response(for: [
            "id": 2,
            "method": "tools/call",
            "params": [
                "name": "import_media",
                "arguments": ["project": directory, "file": image.path],
            ],
        ])
        XCTAssertFalse(try isError(imported))
        let media = try XCTUnwrap(jsonObject(try text(imported))["media"] as? String)

        let added = await server.response(for: [
            "id": 3,
            "method": "tools/call",
            "params": [
                "name": "clips_add",
                "arguments": [
                    "project": directory,
                    "track": "overlay",
                    "media": media,
                    "lane": 2,
                    "index": 1,
                    "duration": 1.5,
                ],
            ],
        ])
        XCTAssertFalse(try isError(added))
        let project = try ProjectStore.open(at: URL(fileURLWithPath: directory, isDirectory: true))
        XCTAssertEqual(project.timeline.preset, .shorts)
        XCTAssertEqual(project.timeline.overlay.map(\.lane), [2])
        XCTAssertEqual(project.timeline.overlayLanes, 3)
        XCTAssertEqual(project.timeline.overlay[0].duration, 1.5)

        let missing = await server.response(for: [
            "id": 4,
            "method": "tools/call",
            "params": ["name": "clips_add", "arguments": ["track": "video"]],
        ])
        XCTAssertTrue(try isError(missing))
        XCTAssertTrue(try text(missing).contains("Missing project"))

        let badPreset = await server.response(for: [
            "id": 5,
            "method": "tools/call",
            "params": [
                "name": "project_create",
                "arguments": ["directory": scratch.appendingPathComponent("Other").path, "preset": "reels"],
            ],
        ])
        XCTAssertTrue(try isError(badPreset))
        XCTAssertTrue(try text(badPreset).contains("preset"))

        let unknown = await server.response(for: [
            "id": 6,
            "method": "tools/call",
            "params": ["name": "explode", "arguments": ["project": directory]],
        ])
        XCTAssertTrue(try isError(unknown))
        XCTAssertTrue(try text(unknown).contains("Unknown tool"))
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

    private func jsonObject(_ text: String) throws -> [String: Any] {
        let data = Data(text.utf8)
        return try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    private func writePNG(_ url: URL) throws {
        guard let context = CGContext(
            data: nil,
            width: 20,
            height: 20,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            XCTFail("Could not create an image context.")
            return
        }
        context.setFillColor(CGColor(red: 1, green: 0, blue: 0, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 20, height: 20))
        let image = try XCTUnwrap(context.makeImage())
        let dest = try XCTUnwrap(CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(dest, image, nil)
        XCTAssertTrue(CGImageDestinationFinalize(dest))
    }
}
