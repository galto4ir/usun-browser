import CoreGraphics

/// Where a layout's panes and dividers go in a rectangle with a top-left origin (the
/// content view is flipped). Panes are separated by `gap`; the gap is the divider.
public struct SplitFrames: Equatable, Sendable {
    public struct Pane: Equatable, Sendable {
        public let tabID: String
        public let rect: CGRect
    }

    /// The gap between children `index` and `index + 1` of the split at `path`.
    public struct Divider: Equatable, Sendable {
        public let path: [Int]
        public let index: Int
        public let axis: SplitAxis
        public let rect: CGRect
        /// The split's length along its axis without the gaps: dragging by d points moves
        /// the divider by d / length of a share.
        public let length: CGFloat
    }

    public let panes: [Pane]
    public let dividers: [Divider]

    public static func compute(_ layout: SplitLayout, in bounds: CGRect, gap: CGFloat) -> SplitFrames {
        var panes: [Pane] = []
        var dividers: [Divider] = []
        func place(_ node: SplitLayout, _ rect: CGRect, _ path: [Int]) {
            switch node {
            case .pane(let id):
                panes.append(Pane(tabID: id, rect: rect))
            case .split(let axis, let children, let fractions):
                let full = axis == .row ? rect.width : rect.height
                let length = max(full - gap * CGFloat(children.count - 1), 0)
                var start: CGFloat = 0
                for (index, child) in children.enumerated() {
                    // Each child but the last gets its rounded share; the last takes the rest.
                    let isLast = index == children.count - 1
                    // A missing fraction is an equal share; nothing goes past the split's far edge.
                    let share = index < fractions.count ? CGFloat(fractions[index]) : 1 / CGFloat(children.count)
                    let size = isLast ? max(full - start, 0) : min(max((length * share).rounded(), 0), max(full - start, 0))
                    let childRect = axis == .row
                        ? CGRect(x: rect.minX + start, y: rect.minY, width: size, height: rect.height)
                        : CGRect(x: rect.minX, y: rect.minY + start, width: rect.width, height: size)
                    place(child, childRect, path + [index])
                    if !isLast {
                        let room = max(full - start - size, 0)
                        let thickness = min(gap, room)
                        let dividerRect = axis == .row
                            ? CGRect(x: rect.minX + start + size, y: rect.minY, width: thickness, height: rect.height)
                            : CGRect(x: rect.minX, y: rect.minY + start + size, width: rect.width, height: thickness)
                        dividers.append(Divider(path: path, index: index, axis: axis, rect: dividerRect, length: length))
                    }
                    start = min(start + size + gap, full)
                }
            }
        }
        place(layout, bounds, [])
        // Parents' dividers first (outermost first), then by path and position.
        let sorted = dividers.sorted { a, b in
            if a.path.count != b.path.count { return a.path.count < b.path.count }
            if a.path != b.path { return a.path.lexicographicallyPrecedes(b.path) }
            return a.index < b.index
        }
        return SplitFrames(panes: panes, dividers: sorted)
    }

    /// The pane under `point`, or nil (a divider, or outside).
    public func pane(at point: CGPoint) -> String? {
        panes.first { $0.rect.contains(point) }?.tabID
    }

    /// The divider under `point`, or nil. Where hit areas overlap, the outer divider wins
    /// (the list is sorted outermost first).
    public func divider(at point: CGPoint) -> Divider? {
        dividers.first { $0.rect.contains(point) }
    }

    /// The edge of `rect` a drop at `point` means: the nearest edge, if the point is in
    /// that edge's quarter of the pane (relative to the pane's size); nil in the middle or
    /// outside.
    public static func dropEdge(at point: CGPoint, in rect: CGRect) -> SplitEdge? {
        guard rect.contains(point), rect.width > 0, rect.height > 0 else { return nil }
        let distances: [(SplitEdge, CGFloat)] = [
            (.left, (point.x - rect.minX) / rect.width),
            (.right, (rect.maxX - point.x) / rect.width),
            (.top, (point.y - rect.minY) / rect.height),
            (.bottom, (rect.maxY - point.y) / rect.height),
        ]
        guard let nearest = distances.min(by: { $0.1 < $1.1 }), nearest.1 <= 0.25 else { return nil }
        return nearest.0
    }
}
