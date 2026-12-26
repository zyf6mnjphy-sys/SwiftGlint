import CoreGraphics
import XCTest
import SwiftGlintCore

final class HUDPlacementTests: XCTestCase {
    private let screen = CGRect(x: 0, y: 0, width: 900, height: 680)
    private let visible = CGRect(x: 0, y: 70, width: 900, height: 585)
    private let sizes = [CGSize(width: 236, height: 32), CGSize(width: 236, height: 57), CGSize(width: 236, height: 82)]

    func testLargestPrefixFitsAvailableSpaceBelowIME() throws {
        for (space, count) in [(100, 3), (82, 3), (81, 2), (60, 2), (57, 2), (56, 1), (35, 1), (32, 1), (31, 0), (0, 0)] {
            let candidate = CGRect(x: 100, y: 4 + 5 + space, width: 350, height: 28)
            let fit = HUDPlacement.fittingPrefix(sizes: sizes, beside: candidate, inside: screen, visibleFrame: visible)
            XCTAssertEqual(fit?.entryCount ?? 0, count, "Available space: \(space)pt")
            if count > 0 {
                let frame = try XCTUnwrap(fit?.frame)
                XCTAssertEqual(frame.height, sizes[count - 1].height)
                XCTAssertEqual(frame.maxY, candidate.minY - 5)
                XCTAssertGreaterThanOrEqual(frame.minY, screen.minY + 4)
                XCTAssertFalse(frame.intersects(candidate))
            }
        }
    }

    func testMovingCandidateRestoresPrefixesFromAllOriginalSizes() {
        for (space, count) in [(100, 3), (60, 2), (35, 1), (20, 0), (35, 1), (60, 2), (100, 3)] {
            let candidate = CGRect(x: 100, y: 4 + 5 + space, width: 350, height: 28)
            XCTAssertEqual(HUDPlacement.fittingPrefix(sizes: sizes, beside: candidate, inside: screen,
                                                      visibleFrame: visible)?.entryCount ?? 0, count)
        }
    }

    func testDockReservationDoesNotHideWordThatFitsAbovePhysicalBottom() throws {
        let candidate = CGRect(x: 100, y: 44, width: 350, height: 28)
        let fit = try XCTUnwrap(HUDPlacement.fittingPrefix(sizes: sizes, beside: candidate,
                                                          inside: screen, visibleFrame: visible))
        XCTAssertEqual(fit.entryCount, 1)
        XCTAssertEqual(fit.frame, CGRect(x: 100, y: 7, width: 236, height: 32))
        XCTAssertLessThan(fit.frame.minY, visible.minY)
    }

    func testVisibleFramePreservesSideDockAndRightEdgeClamping() throws {
        let sideDock = CGRect(x: 70, y: 0, width: 830, height: 655)
        let nearLeft = CGRect(x: 10, y: 200, width: 350, height: 28)
        let left = try XCTUnwrap(HUDPlacement.frame(size: sizes[2], beside: nearLeft,
                                                   inside: screen, visibleFrame: sideDock))
        XCTAssertEqual(left.minX, sideDock.minX + 6)
        XCTAssertEqual(left.maxY, nearLeft.minY - 5)

        let nearRight = CGRect(x: 850, y: 200, width: 40, height: 28)
        let right = try XCTUnwrap(HUDPlacement.frame(size: sizes[2], beside: nearRight,
                                                    inside: screen, visibleFrame: sideDock))
        XCTAssertEqual(right.maxX, sideDock.maxX - 6)
        XCTAssertEqual(right.maxY, nearRight.minY - 5)
    }

    func testBottomLimitUsesSecondaryScreensPhysicalOrigin() throws {
        let secondary = CGRect(x: -900, y: -300, width: 900, height: 680)
        let visible = CGRect(x: -900, y: -230, width: 900, height: 585)
        let candidate = CGRect(x: -500, y: -259, width: 350, height: 28)
        let fit = try XCTUnwrap(HUDPlacement.fittingPrefix(sizes: sizes, beside: candidate,
                                                          inside: secondary, visibleFrame: visible))
        XCTAssertEqual(fit.entryCount, 1)
        XCTAssertEqual(fit.frame.minY, secondary.minY + 4)
        XCTAssertEqual(fit.frame.maxY, candidate.minY - 5)
    }

    func testPrefixesAreLimitedToThreeAvailableEntries() {
        let candidate = CGRect(x: 100, y: 300, width: 350, height: 28)
        XCTAssertEqual(HUDPlacement.fittingPrefix(sizes: sizes + [CGSize(width: 236, height: 107)],
                                                 beside: candidate, inside: screen)?.entryCount, 3)
        XCTAssertEqual(HUDPlacement.fittingPrefix(sizes: Array(sizes.prefix(2)),
                                                 beside: candidate, inside: screen)?.entryCount, 2)
        XCTAssertNil(HUDPlacement.fittingPrefix(sizes: [], beside: candidate, inside: screen))
    }

    func testHUDNeverCrossesVisibleTopOrUsesAnOffscreenCandidate() {
        let aboveTop = CGRect(x: 100, y: visible.maxY + 10, width: 350, height: 28)
        XCTAssertNil(HUDPlacement.fittingPrefix(sizes: sizes, beside: aboveTop, inside: screen, visibleFrame: visible))
        let offscreen = CGRect(x: 100, y: -40, width: 350, height: 28)
        XCTAssertNil(HUDPlacement.fittingPrefix(sizes: sizes, beside: offscreen, inside: screen, visibleFrame: visible))
    }
}
