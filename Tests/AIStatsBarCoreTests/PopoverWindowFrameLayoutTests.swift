import CoreGraphics
import XCTest
@testable import AIStatsBarCore

final class PopoverWindowFrameLayoutTests: XCTestCase {
    func testShrinkKeepsTopEdgePinnedWhenRootViewIsCenteredInsideOversizedWindow() {
        let screenFrame = CGRect(x: 0, y: 63, width: 2560, height: 1347)
        let result = PopoverWindowFrameLayout.topAnchoredFrame(
            currentFrame: CGRect(x: 1754, y: 125, width: 480, height: 1283),
            contentLayoutRect: CGRect(x: 0, y: 0, width: 480, height: 1283),
            rootViewRectInWindow: CGRect(x: 0, y: 301.5, width: 480, height: 680),
            visibleScreenFrame: screenFrame
        )

        XCTAssertEqual(result, CGRect(x: 1754, y: 728, width: 480, height: 680))
        XCTAssertEqual(result?.maxY, 1408)
    }

    func testGrowBackKeepsTopEdgePinnedWhenRootViewOverflowsSmallerWindow() {
        let screenFrame = CGRect(x: 0, y: 63, width: 2560, height: 1347)
        let result = PopoverWindowFrameLayout.topAnchoredFrame(
            currentFrame: CGRect(x: 1754, y: 728, width: 480, height: 680),
            contentLayoutRect: CGRect(x: 0, y: 0, width: 480, height: 680),
            rootViewRectInWindow: CGRect(x: 0, y: -301.5, width: 480, height: 1283),
            visibleScreenFrame: screenFrame
        )

        XCTAssertEqual(result, CGRect(x: 1754, y: 125, width: 480, height: 1283))
        XCTAssertEqual(result?.maxY, 1408)
    }

    func testReturnsNilDuringNativeTopAlignedSpringResize() {
        let screenFrame = CGRect(x: 0, y: 63, width: 2560, height: 1347)
        let result = PopoverWindowFrameLayout.topAnchoredFrame(
            currentFrame: CGRect(x: 1695, y: 698, width: 480, height: 710),
            contentLayoutRect: CGRect(x: 0, y: 0, width: 480, height: 710),
            rootViewRectInWindow: CGRect(x: 0, y: 2, width: 480, height: 708),
            visibleScreenFrame: screenFrame
        )

        XCTAssertNil(result)
    }

    func testReturnsNilForPreLayoutUnplacedView() {
        let screenFrame = CGRect(x: 0, y: 63, width: 2560, height: 1347)
        let result = PopoverWindowFrameLayout.topAnchoredFrame(
            currentFrame: CGRect(x: 1695, y: 1006, width: 480, height: 402),
            contentLayoutRect: CGRect(x: 0, y: 0, width: 480, height: 402),
            rootViewRectInWindow: CGRect(x: -240, y: -201, width: 480, height: 402),
            visibleScreenFrame: screenFrame
        )

        XCTAssertNil(result)
    }

    func testClampsHeightAndBottomToVisibleScreenFrameOnSecondaryDisplay() {
        let secondaryVisibleFrame = CGRect(x: 0, y: -1080, width: 1920, height: 1050)

        let shrunk = PopoverWindowFrameLayout.topAnchoredFrame(
            currentFrame: CGRect(x: 1200, y: -1050, width: 480, height: 1020),
            contentLayoutRect: CGRect(x: 0, y: 0, width: 480, height: 1020),
            rootViewRectInWindow: CGRect(x: 0, y: 210, width: 480, height: 600),
            visibleScreenFrame: secondaryVisibleFrame
        )
        XCTAssertEqual(shrunk, CGRect(x: 1200, y: -630, width: 480, height: 600))
        XCTAssertEqual(shrunk?.maxY, -30)

        let clampedOverflow = PopoverWindowFrameLayout.topAnchoredFrame(
            currentFrame: CGRect(x: 1200, y: -630, width: 480, height: 600),
            contentLayoutRect: CGRect(x: 0, y: 0, width: 480, height: 600),
            rootViewRectInWindow: CGRect(x: 0, y: -300, width: 480, height: 1200),
            visibleScreenFrame: secondaryVisibleFrame
        )
        XCTAssertEqual(clampedOverflow, CGRect(x: 1200, y: -1080, width: 480, height: 1050))
        if let clampedOverflow {
            XCTAssertGreaterThanOrEqual(clampedOverflow.minY, secondaryVisibleFrame.minY)
            XCTAssertLessThanOrEqual(clampedOverflow.maxY, secondaryVisibleFrame.maxY)
        }
    }

    func testPreservesWindowChromeHeightDelta() {
        let screenFrame = CGRect(x: 0, y: 0, width: 1920, height: 1080)
        let result = PopoverWindowFrameLayout.topAnchoredFrame(
            currentFrame: CGRect(x: 100, y: 100, width: 480, height: 900),
            contentLayoutRect: CGRect(x: 0, y: 0, width: 480, height: 880),
            rootViewRectInWindow: CGRect(x: 0, y: 140, width: 480, height: 600),
            visibleScreenFrame: screenFrame
        )

        XCTAssertEqual(result, CGRect(x: 100, y: 380, width: 480, height: 620))
    }
}
