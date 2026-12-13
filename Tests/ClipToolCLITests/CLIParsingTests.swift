import Foundation
import XCTest

@testable import clip_tool

final class CLIParsingTests: XCTestCase {
    func testProjectPathsExpandAndDefaultToTheWorkingDirectory() throws {
        let home = try ProjectOptions.parse(["--project", "~/Movies/Cut"])
        XCTAssertEqual(home.url().path, ("~/Movies/Cut" as NSString).expandingTildeInPath)
        XCTAssertFalse(home.url().path.contains("~"))

        let here = try ProjectOptions.parse([])
        XCTAssertEqual(here.url().path, FileManager.default.currentDirectoryPath)
    }

    func testClipAddKeepsLaneAndSourceIn() throws {
        let command = try ClipsCommand.Add.parse([
            "--project", "/tmp/edit",
            "--track", "overlay",
            "--media", "media/logo.png",
            "--in", "1.5",
            "--out", "4",
            "--lane", "3",
        ])
        XCTAssertEqual(command.options.project, "/tmp/edit")
        XCTAssertEqual(command.track, .overlay)
        XCTAssertEqual(command.media, "media/logo.png")
        XCTAssertEqual(command.sourceIn, 1.5)
        XCTAssertEqual(command.sourceOut, 4)
        XCTAssertEqual(command.lane, 3)
        XCTAssertNil(command.index)
    }

    func testUnknownTrackAndPresetAreRejected() {
        XCTAssertThrowsError(try ClipsCommand.Add.parse(["--track", "caption", "--media", "media/a.mp4"]))
        XCTAssertThrowsError(try ProjectCommand.Create.parse(["/tmp/cut", "--preset", "reels"]))
    }

    func testProjectCreateDefaultsToYouTube() throws {
        let command = try ProjectCommand.Create.parse(["/tmp/cut"])
        XCTAssertEqual(command.directory, "/tmp/cut")
        XCTAssertEqual(command.preset, .youtube)
    }

    func testScreenshotsAcceptAListOfTimes() throws {
        let command = try ScreenshotsCommand.parse([
            "--clip", "c1",
            "--times", "0.5", "1.25",
            "--count", "2",
        ])
        XCTAssertEqual(command.clip, "c1")
        XCTAssertEqual(command.times, [0.5, 1.25])
        XCTAssertEqual(command.count, 2)
        XCTAssertNil(command.at)
    }

    func testExportNamesTheFileAndThePreset() throws {
        let command = try ExportCommand.parse(["--preset", "tiktok", "--out", "exports/cut.mp4"])
        XCTAssertEqual(command.preset, .tiktok)
        XCTAssertEqual(command.out, "exports/cut.mp4")
    }
}
