import Foundation
import CoreGraphics

/// Pure geometric model for positioning the Dynamic Island window and hit regions
/// on both notched MacBook displays and standard external monitors.
public struct NotchMetrics: Equatable, Sendable {
    public let screenFrame: CGRect
    public let notchWidth: CGFloat
    public let notchHeight: CGFloat
    public let hasHardwareNotch: Bool

    /// Outer panel frame (in Cocoa screen coordinates, origin bottom-left) large enough
    /// to render the expanded island and subtle glow/shadow without clipping.
    public let panelFrame: CGRect

    /// Size of the island when collapsed with an active Live Activity (e.g. music / timer).
    public let closedIslandSize: CGSize

    /// Size of the island when expanded (width x total height including notch height).
    public let expandedIslandSize: CGSize

    /// Screen-coordinate rectangle for hover/click detection over the notch/pill trigger.
    public let notchTriggerRect: CGRect

    /// Screen-coordinate rectangle covering the full expanded island (plus slight hover grace).
    public let expandedHitRect: CGRect

    public init(
        screenFrame: CGRect,
        safeAreaTop: CGFloat,
        auxiliaryTopLeftArea: CGRect?,
        auxiliaryTopRightArea: CGRect?,
        compactWingWidth: CGFloat = 46,
        expandedContentWidth: CGFloat = 420,
        expandedContentHeight: CGFloat = 188
    ) {
        self.screenFrame = screenFrame

        let detectedNotchWidth: CGFloat
        let detectedNotchHeight: CGFloat
        let hasNotch: Bool

        if safeAreaTop > 0,
           let left = auxiliaryTopLeftArea,
           let right = auxiliaryTopRightArea,
           right.minX > left.maxX {
            detectedNotchWidth = right.minX - left.maxX
            detectedNotchHeight = safeAreaTop
            hasNotch = true
        } else if safeAreaTop > 0 {
            detectedNotchWidth = 180
            detectedNotchHeight = safeAreaTop
            hasNotch = true
        } else {
            detectedNotchWidth = 172
            detectedNotchHeight = 28
            hasNotch = false
        }

        self.notchWidth = detectedNotchWidth
        self.notchHeight = detectedNotchHeight
        self.hasHardwareNotch = hasNotch

        let closedWidth = detectedNotchWidth + (compactWingWidth * 2)
        self.closedIslandSize = CGSize(width: closedWidth, height: detectedNotchHeight)

        let totalExpandedWidth = max(expandedContentWidth, closedWidth)
        let totalExpandedHeight = detectedNotchHeight + expandedContentHeight
        self.expandedIslandSize = CGSize(width: totalExpandedWidth, height: totalExpandedHeight)

        // Panel sits anchored to the very top-center of the screen with small horizontal/bottom padding
        // so shadows and corner animations never clip.
        let horizontalPadding: CGFloat = 24
        let bottomPadding: CGFloat = 24
        let panelWidth = totalExpandedWidth + (horizontalPadding * 2)
        let panelHeight = totalExpandedHeight + bottomPadding
        let panelOriginX = screenFrame.midX - (panelWidth / 2)
        let panelOriginY = screenFrame.maxY - panelHeight

        self.panelFrame = CGRect(x: panelOriginX, y: panelOriginY, width: panelWidth, height: panelHeight)

        // Trigger rect covers the physical notch (or top-center pill) with slight horizontal margin.
        let triggerWidth = detectedNotchWidth + 24
        let triggerHeight = max(detectedNotchHeight, 28) + 6
        self.notchTriggerRect = CGRect(
            x: screenFrame.midX - (triggerWidth / 2),
            y: screenFrame.maxY - triggerHeight,
            width: triggerWidth,
            height: triggerHeight
        )

        // Expanded hit rect matches the expanded island plus a tiny 8pt tolerance margin.
        let hitMargin: CGFloat = 8
        self.expandedHitRect = CGRect(
            x: screenFrame.midX - (totalExpandedWidth / 2) - hitMargin,
            y: screenFrame.maxY - totalExpandedHeight - hitMargin,
            width: totalExpandedWidth + (hitMargin * 2),
            height: totalExpandedHeight + hitMargin
        )
    }

    /// Computes compact width dynamically based on whether left/right wings are active.
    public func compactSize(hasLeftWing: Bool, hasRightWing: Bool, wingWidth: CGFloat = 46) -> CGSize {
        if !hasLeftWing && !hasRightWing {
            return CGSize(width: notchWidth, height: notchHeight)
        }
        let extraLeft: CGFloat = hasLeftWing ? wingWidth : 10
        let extraRight: CGFloat = hasRightWing ? wingWidth : 10
        return CGSize(width: notchWidth + extraLeft + extraRight, height: notchHeight)
    }
}
