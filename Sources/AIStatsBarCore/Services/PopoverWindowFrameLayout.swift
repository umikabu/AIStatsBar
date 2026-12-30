import CoreGraphics

/// Computes top-anchored popover window frames when SwiftUI changes content height inside a compatibility `MenuBarExtra` window.
public enum PopoverWindowFrameLayout {
    public static func topAnchoredFrame(
        currentFrame: CGRect,
        contentLayoutRect: CGRect,
        rootViewRectInWindow: CGRect,
        visibleScreenFrame: CGRect?
    ) -> CGRect? {
        guard rootViewRectInWindow.width > 1,
              rootViewRectInWindow.height > 1,
              contentLayoutRect.height > 1,
              rootViewRectInWindow.minX >= -0.5 else {
            return nil
        }

        // Native macOS 26+ MenuBarExtraWindow keeps rootViewRectInWindow.maxY pinned to contentLayoutRect.maxY
        // on every frame (even mid-spring animation). Pre-26 / legacy MenuBarExtraWindow leaves the window stuck
        // at its previous height and vertically centers the SwiftUI root view inside it, detaching maxY in either
        // direction (shrinking leaves a top gap; growing overflows past the top edge).
        let topEdgeOffset = abs(contentLayoutRect.maxY - rootViewRectInWindow.maxY)
        let heightDelta = abs(contentLayoutRect.height - rootViewRectInWindow.height)
        guard topEdgeOffset > 0.5, heightDelta > 0.5 else {
            return nil
        }

        let chromeHeight = max(0, currentFrame.height - contentLayoutRect.height)
        let desiredHeight = round(rootViewRectInWindow.height + chromeHeight)
        guard abs(currentFrame.height - desiredHeight) > 0.5 else {
            return nil
        }

        let clampedHeight: CGFloat
        if let visibleScreenFrame, visibleScreenFrame.height > 0 {
            clampedHeight = min(desiredHeight, max(120, floor(visibleScreenFrame.height)))
        } else {
            clampedHeight = desiredHeight
        }

        let topY = visibleScreenFrame.map { min(currentFrame.maxY, $0.maxY) } ?? currentFrame.maxY
        var originY = topY - clampedHeight
        if let visibleScreenFrame {
            originY = max(visibleScreenFrame.minY, originY)
        }

        let nextFrame = CGRect(
            x: currentFrame.origin.x,
            y: round(originY),
            width: currentFrame.width,
            height: clampedHeight
        )
        guard abs(nextFrame.origin.y - currentFrame.origin.y) > 0.5
            || abs(nextFrame.height - currentFrame.height) > 0.5 else {
            return nil
        }
        return nextFrame
    }
}
