import CoreGraphics
import XCTest
import SwiftGlintCore

final class CandidateDwellTests: XCTestCase {
    private let first = CandidateSnapshot(text: "效率", windowFrame: CGRect(x: 100, y: 300, width: 230, height: 25), processID: 1)
    private let second = CandidateSnapshot(text: "显示器", windowFrame: CGRect(x: 100, y: 300, width: 230, height: 25), processID: 1)

    func testCandidateMustRemainSelectedForDwell() {
        var dwell = CandidateDwell()
        XCTAssertEqual(dwell.update(first, now: 5, delay: 0.1), .none)
        XCTAssertEqual(dwell.update(second, now: 5.04, delay: 0.1), .none)
        XCTAssertEqual(dwell.update(second, now: 5.10, delay: 0.1), .none)
        XCTAssertEqual(dwell.update(second, now: 5.15, delay: 0.1), .show(second))
        XCTAssertEqual(dwell.update(second, now: 5.20, delay: 0.1), .none)
        XCTAssertEqual(dwell.update(nil, now: 5.21, delay: 0.1), .hide)
        XCTAssertNil(dwell.deadline(delay: 0.1))
    }

    func testZeroDwellShowsAndReplacesImmediately() {
        var dwell = CandidateDwell()
        XCTAssertEqual(dwell.update(first, now: 1, delay: 0), .show(first))
        XCTAssertEqual(dwell.update(second, now: 1.01, delay: 0), .show(second))
    }

    func testGeometryMovesWithoutRestartingDwell() {
        var dwell = CandidateDwell()
        let moved = CandidateSnapshot(text: first.text, windowFrame: first.windowFrame.offsetBy(dx: 45, dy: 0), processID: 1)
        XCTAssertEqual(dwell.update(first, now: 3, delay: 0.1), .none)
        XCTAssertEqual(dwell.update(moved, now: 3.11, delay: 0.1), .show(moved))
        XCTAssertEqual(dwell.update(first, now: 3.12, delay: 0.1), .move(first))
        let anotherHost = CandidateSnapshot(text: first.text, windowFrame: first.windowFrame, processID: 2)
        XCTAssertEqual(dwell.update(anotherHost, now: 3.13, delay: 0.1), .hide)
        XCTAssertEqual(dwell.update(nil, now: 3.15, delay: 0.1), .none)
        XCTAssertEqual(dwell.update(anotherHost, now: 3.26, delay: 0.1), .none)
    }

    func testHUDDefaultsBelowAndAlignsWithCandidateLeftEdge() throws {
        let screen = CGRect(x: 0, y: 0, width: 900, height: 680)
        let candidate = CGRect(x: 100, y: 300, width: 410, height: 24)
        let size = CGSize(width: 240, height: 90)
        let frame = try XCTUnwrap(HUDPlacement.frame(size: size, beside: candidate, inside: screen))
        XCTAssertEqual(frame.minX, candidate.minX)
        XCTAssertEqual(frame.maxY, candidate.minY - 5)
        XCTAssertTrue(screen.contains(frame))
        XCTAssertFalse(frame.intersects(candidate))
    }

    func testHUDHidesAtBottomEdgeEvenWhenThereIsRoomAbove() {
        let screen = CGRect(x: -900, y: 60, width: 900, height: 680)
        let candidate = CGRect(x: -420, y: 80, width: 410, height: 24)
        let size = CGSize(width: 240, height: 90)
        XCTAssertNil(HUDPlacement.frame(size: size, beside: candidate, inside: screen))
    }

    func testHUDClampsToRightScreenEdgeWithoutLeavingVerticalPlacement() throws {
        let screen = CGRect(x: 0, y: 0, width: 900, height: 680)
        let candidate = CGRect(x: 815, y: 300, width: 76, height: 24)
        let size = CGSize(width: 240, height: 90)
        let frame = try XCTUnwrap(HUDPlacement.frame(size: size, beside: candidate, inside: screen))
        XCTAssertEqual(frame.maxX, screen.maxX - 6)
        XCTAssertEqual(frame.maxY, candidate.minY - 5)
        XCTAssertFalse(frame.intersects(candidate))
    }

    func testHUDHidesEvenWhenThereIsRoomOnEitherSide() {
        let screen = CGRect(x: 0, y: 0, width: 900, height: 160)
        let candidate = CGRect(x: 300, y: 65, width: 200, height: 30)
        let size = CGSize(width: 240, height: 90)
        XCTAssertNil(HUDPlacement.frame(size: size, beside: candidate, inside: screen))

        let nearRight = candidate.offsetBy(dx: 380, dy: 0)
        XCTAssertNil(HUDPlacement.frame(size: size, beside: nearRight, inside: screen))
        XCTAssertNil(HUDPlacement.frame(size: size, beside: screen, inside: screen))
    }
}
