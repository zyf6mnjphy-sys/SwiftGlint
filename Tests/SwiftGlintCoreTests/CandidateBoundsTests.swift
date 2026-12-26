import CoreGraphics
import XCTest
import SwiftGlintCore

final class CandidateBoundsTests: XCTestCase {
    // Chrome, SCIM "现在 / 限制 / 🚫 / 下载 / ⏬ / 现状", captured in AX coordinates.
    private let chromeItems = [CGRect(x: 142, y: 107, width: 56, height: 28),
                               CGRect(x: 198, y: 107, width: 56, height: 28),
                               CGRect(x: 254, y: 107, width: 45, height: 28),
                               CGRect(x: 299, y: 107, width: 56, height: 28),
                               CGRect(x: 355, y: 107, width: 45, height: 28),
                               CGRect(x: 400, y: 107, width: 56, height: 28)]

    func testSingleRowIgnoresReservedContainerHeight() throws {
        let list = CGRect(x: 142, y: 107, width: 397, height: 144)
        // Also cover an oversized root, instead of the tight root in this live capture.
        let root = CGRect(x: 142, y: 107, width: 397, height: 160)
        let bounds = try XCTUnwrap(CandidateBounds.frame(visibleItems: chromeItems, selectedItem: chromeItems[0], containers: [list, root]))
        XCTAssertEqual(bounds, CGRect(x: 142, y: 107, width: 318, height: 32))
        XCTAssertLessThan(bounds.maxY, list.maxY - 100)
    }

    func testTightContainerClipsBezelPaddingWithoutMovingTheVisibleBottomEdge() {
        let list = CGRect(x: 142, y: 107, width: 397, height: 144)
        let root = CGRect(x: 142, y: 107, width: 397, height: 28)
        XCTAssertEqual(CandidateBounds.frame(visibleItems: chromeItems, selectedItem: chromeItems[0], containers: [list, root]),
                       CGRect(x: 142, y: 107, width: 318, height: 28))
    }

    func testUnrelatedOrInvalidContainersCannotMoveVisibleItems() {
        let item = CGRect(x: 100, y: 200, width: 56, height: 28)
        let containers = [CGRect(x: 0, y: 0, width: 80, height: 80), .zero, .null, .infinite]
        XCTAssertEqual(CandidateBounds.frame(visibleItems: [item], selectedItem: nil, containers: containers),
                       item.insetBy(dx: -4, dy: -4))
    }

    func testSelectedItemWorksWithoutVisibleChildFrames() {
        let selected = CGRect(x: -800, y: 200, width: 56, height: 28)
        XCTAssertEqual(CandidateBounds.frame(visibleItems: [], selectedItem: selected),
                       CGRect(x: -804, y: 196, width: 64, height: 36))
    }

    func testExpandedRowsKeepTheirVisibleHeight() {
        let items = [CGRect(x: 100, y: 200, width: 180, height: 28),
                     CGRect(x: 100, y: 228, width: 180, height: 28),
                     CGRect(x: 100, y: 256, width: 180, height: 28)]
        XCTAssertEqual(CandidateBounds.frame(visibleItems: items, selectedItem: items[1]),
                       CGRect(x: 96, y: 196, width: 188, height: 92))
    }

    func testSelectedItemCompletesPartialVisibleChildren() {
        let visible = CGRect(x: 100, y: 200, width: 56, height: 28)
        let selected = CGRect(x: 156, y: 200, width: 56, height: 28)
        XCTAssertEqual(CandidateBounds.frame(visibleItems: [visible], selectedItem: selected),
                       CGRect(x: 96, y: 196, width: 120, height: 36))
    }

    func testInvalidFramesCannotEnlargeCandidateBounds() {
        let invalid = [CGRect.zero, .null, .infinite,
                       CGRect(x: 10, y: 20, width: -20, height: 28),
                       CGRect(x: CGFloat.nan, y: 20, width: 56, height: 28),
                       CGRect(x: 10, y: 20, width: 56, height: CGFloat.infinity)]
        let selected = CGRect(x: 100, y: 200, width: 56, height: 28)
        XCTAssertEqual(CandidateBounds.frame(visibleItems: invalid, selectedItem: selected),
                       selected.insetBy(dx: -4, dy: -4))
        XCTAssertNil(CandidateBounds.frame(visibleItems: invalid, selectedItem: .zero))
        XCTAssertNil(CandidateBounds.frame(visibleItems: [], selectedItem: nil))
    }

    func testHUDUsesTightBottomEdgeAfterAXCoordinateConversion() throws {
        let bounds = try XCTUnwrap(CandidateBounds.frame(
            visibleItems: [CGRect(x: 100, y: 400, width: 350, height: 28)], selectedItem: nil))
        let screen = CGRect(x: 0, y: 0, width: 1920, height: 1080)
        let candidate = CGRect(x: bounds.minX, y: screen.maxY - bounds.maxY,
                               width: bounds.width, height: bounds.height)
        let hud = try XCTUnwrap(HUDPlacement.frame(size: CGSize(width: 239, height: 105),
                                                 beside: candidate, inside: screen))
        XCTAssertEqual(candidate.height, 36)
        XCTAssertEqual(hud.maxY, candidate.minY - 5)
        XCTAssertEqual(hud.minX, candidate.minX)
    }

    func testLiveChromeFramesPlaceHUDBelowVisibleRowWithFivePointGap() throws {
        let bounds = try XCTUnwrap(CandidateBounds.frame(
            visibleItems: chromeItems, selectedItem: chromeItems[0],
            containers: [CGRect(x: 142, y: 107, width: 397, height: 144),
                         CGRect(x: 142, y: 107, width: 397, height: 28)]))
        let screen = CGRect(x: 0, y: 0, width: 1920, height: 1080)
        let candidate = CGRect(x: bounds.minX, y: screen.maxY - bounds.maxY,
                               width: bounds.width, height: bounds.height)
        let hud = try XCTUnwrap(HUDPlacement.frame(size: CGSize(width: 236, height: 82),
                                                 beside: candidate, inside: screen))
        XCTAssertEqual(candidate, CGRect(x: 142, y: 945, width: 318, height: 28))
        XCTAssertEqual(hud, CGRect(x: 142, y: 858, width: 236, height: 82))
        XCTAssertEqual(candidate.minY - hud.maxY, 5)
    }
}
