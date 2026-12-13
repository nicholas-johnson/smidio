import XCTest

@testable import clip_tool

final class SplitScreenCLITests: XCTestCase {
    func testLayoutTakesAStartAndATransition() throws {
        let command = try LayoutCommand.parse(["split", "--start", "12", "--transition", "0.4"])
        XCTAssertEqual(command.layout, .split)
        XCTAssertEqual(command.start, 12)
        XCTAssertEqual(command.transition, 0.4)
    }

    func testLayoutLeavesTheTimingAloneWhenItIsOmitted() throws {
        let command = try LayoutCommand.parse(["single"])
        XCTAssertEqual(command.layout, .single)
        XCTAssertNil(command.start)
        XCTAssertNil(command.transition)
    }

    func testLayoutRejectsATimeThatIsNotANumber() {
        XCTAssertThrowsError(try LayoutCommand.parse(["split", "--start", "soon"]))
        XCTAssertThrowsError(try LayoutCommand.parse(["sideways"]))
    }
}
