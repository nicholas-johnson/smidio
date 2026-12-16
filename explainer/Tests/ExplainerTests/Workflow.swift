import ClipToolCore
import XCTest

@testable import ExplainerCore

@MainActor final class WorkflowTests: XCTestCase {
    func project() throws -> URL {
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        _ = try ProjectStore.create(at: root, preset: .youtube)
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        return root
    }

    func call(_ action: String, _ root: URL, _ fields: Object = [:]) async throws
        -> ExplainerCore.Result
    {
        var args = fields
        args["project"] = root.path
        args["name"] = "demo"
        return try await ExplainerCore.perform(
            action, arguments: JSONSerialization.data(withJSONObject: args))
    }

    func testFailedRendersLeaveNoVersion() async throws {
        let root = try project()
        _ = try await call("create", root)
        let dir = root.appendingPathComponent("explainers/demo")
        for html in [
            "<script src='missing.js'></script>",
            "<script src='https://example.invalid/file.js'></script><script>window.render=()=>{}</script>",
            "<script>window.render=()=>new Promise(resolve=>setTimeout(resolve,30000))</script>",
        ] {
            _ = try await call("write", root, ["path": "index.html", "text": html])
            do {
                _ = try await call("render", root, ["width": 320, "height": 180, "duration": 0.1])
                XCTFail("Unexpected success")
            } catch {
                if html.contains("Promise") {
                    XCTAssertTrue(
                        error.localizedDescription.contains("timed out"), error.localizedDescription
                    )
                }
            }
            XCTAssertEqual(try fm.contentsOfDirectory(atPath: dir.path), ["draft"])
            XCTAssertEqual(
                try fm.contentsOfDirectory(atPath: root.appendingPathComponent("media").path), [])
        }
    }

    func testDraftIsolationAndDefaults() async throws {
        let root = try project()
        _ = try await call("create", root)
        let draft = root.appendingPathComponent("explainers/demo/draft")
        let request = try JSONDecoder().decode(
            Request.self, from: Data(#"{"project":"/","duration":8}"#.utf8))
        let settings = try request.settings(draft, preset: .youtube)
        XCTAssertEqual(settings.frames, 240)
        XCTAssertEqual(settings.width, 1920)
        XCTAssertEqual(settings.height, 1080)
        try fm.createSymbolicLink(
            at: draft.appendingPathComponent("outside"), withDestinationURL: root)
        for path in ["../bad", "/bad", "outside/bad"] {
            do {
                _ = try await call("write", root, ["path": path, "text": "bad"])
                XCTFail("Accepted \(path)")
            } catch { XCTAssertTrue(error is Failure) }
        }
        XCTAssertThrowsError(try files(draft))
        XCTAssertFalse(fm.fileExists(atPath: root.appendingPathComponent("bad").path))
    }

    func testCancellationAndBusyProject() async throws {
        let root = try project()
        _ = try await call("create", root)
        let task = Task { try await call("render", root, ["width": 320, "height": 180]) }
        await Task.yield()
        task.cancel()
        do {
            _ = try await task.value
            XCTFail("Expected cancellation")
        } catch is CancellationError {}
        XCTAssertEqual(
            try fm.contentsOfDirectory(atPath: root.appendingPathComponent("media").path), [])
        let fd = open(root.path, O_RDONLY)
        defer { close(fd) }
        XCTAssertEqual(flock(fd, LOCK_EX | LOCK_NB), 0)
        do {
            _ = try await call("render", root)
            XCTFail("Expected busy")
        } catch { XCTAssertTrue(error.localizedDescription.contains("busy")) }
    }
}
