import AppKit

/// Decides, per trackpad gesture, whether a two-finger scroll over the sidebar is a
/// profile swipe, and if so takes the whole gesture.
///
/// - A gesture is considered only if it begins (`.began`) inside the swipe area; every
///   `.began` resets the state, so a gesture that starts elsewhere is never captured.
/// - The axis is locked on the first few `.changed` events from the summed movement:
///   horizontal only if |x| > 2·|y|. Until then events pass on.
/// - Horizontal: the rest of the gesture, its momentum included, is swallowed (only the
///   closing `.ended` passes on, so a view that saw the start also sees the end).
/// - Vertical: the whole gesture passes on (the tab list scrolls and bounces normally).
final class SidebarSwipeTracker {
    /// Whether a gesture beginning with this event is over the swipe area.
    var isInSwipeArea: (NSEvent) -> Bool = { _ in false }
    var onBegan: () -> Void = {}
    /// The swipe's travel since the gesture began (points, right positive; the reverse of
    /// the fingers' movement).
    var onChanged: (CGFloat) -> Void = { _ in }
    /// The fingers lifted, moving at this many points per second (right positive).
    var onEnded: (CGFloat) -> Void = { _ in }
    var onCancelled: () -> Void = {}

    private enum Axis { case undecided, horizontal, vertical }

    private var tracking = false
    private var axis = Axis.undecided
    private var sumX: CGFloat = 0
    private var sumY: CGFloat = 0
    private var velocity: CGFloat = 0
    private var lastTimestamp: TimeInterval = 0
    /// Momentum events after a horizontal gesture are swallowed too.
    private var swallowingMomentum = false

    /// Movement (points) after which the axis is decided.
    private static let lockDistance: CGFloat = 4
    /// Fingers resting this long before lifting means no fling.
    private static let restInterval: TimeInterval = 0.06

    /// Returns the event to pass on, or nil to swallow it.
    func handle(_ event: NSEvent) -> NSEvent? {
        if !event.momentumPhase.isEmpty {
            let swallow = swallowingMomentum
            if event.momentumPhase.contains(.ended) || event.momentumPhase.contains(.cancelled) {
                swallowingMomentum = false
            }
            return swallow ? nil : event
        }
        if event.phase.contains(.began) {
            tracking = event.hasPreciseScrollingDeltas && isInSwipeArea(event)
            axis = .undecided
            sumX = 0
            sumY = 0
            velocity = 0
            lastTimestamp = event.timestamp
            swallowingMomentum = false
            accumulate(event)
            return event
        }
        guard tracking else { return event }

        if event.phase.contains(.changed) {
            accumulate(event)
            switch axis {
            case .undecided:
                guard max(abs(sumX), abs(sumY)) >= Self.lockDistance else { return event }
                if abs(sumX) > 2 * abs(sumY) {
                    axis = .horizontal
                    onBegan()
                    onChanged(sumX)
                    return nil
                }
                axis = .vertical
                return event
            case .horizontal:
                onChanged(sumX)
                return nil
            case .vertical:
                return event
            }
        }
        if event.phase.contains(.ended) || event.phase.contains(.cancelled) {
            let wasHorizontal = axis == .horizontal
            tracking = false
            axis = .undecided
            if wasHorizontal {
                swallowingMomentum = true
                if event.phase.contains(.cancelled) {
                    onCancelled()
                } else {
                    let resting = event.timestamp - lastTimestamp > Self.restInterval
                    onEnded(resting ? 0 : velocity)
                }
            }
            return event
        }
        return axis == .horizontal ? nil : event
    }

    /// Adds the event's finger movement and updates the (smoothed) horizontal velocity.
    private func accumulate(_ event: NSEvent) {
        // The reverse of the fingers' movement, whatever the "natural scrolling" setting
        // is: swiping the fingers left brings in the previous Profile, right the next one
        // (the user asked for this direction on 2026-12-15).
        let dx = event.isDirectionInvertedFromDevice ? -event.scrollingDeltaX : event.scrollingDeltaX
        sumX += dx
        sumY += abs(event.scrollingDeltaY)
        let dt = event.timestamp - lastTimestamp
        if dt > 0, dx != 0 {
            let instant = dx / CGFloat(dt)
            velocity = velocity == 0 ? instant : 0.6 * velocity + 0.4 * instant
        }
        if dx != 0 || event.scrollingDeltaY != 0 {
            lastTimestamp = event.timestamp
        }
    }
}
