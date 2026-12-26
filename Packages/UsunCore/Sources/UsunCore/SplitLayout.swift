import Foundation

/// How a split lays out its children: `row` side by side (left to right), `column`
/// stacked (top to bottom).
public enum SplitAxis: String, Sendable, Codable {
    case row
    case column
}

/// Where a new pane goes beside an existing one.
public enum SplitEdge: Sendable, Equatable {
    case left, right, top, bottom

    public var axis: SplitAxis { self == .left || self == .right ? .row : .column }
    /// Left and top put the new pane first.
    var isBefore: Bool { self == .left || self == .top }
}

/// The panes of a split view (spec 2026-12-15 §3.1): a tab, or a row or column of
/// children with their shares (`fractions`, positive, summing to 1). Panes are tab ids.
public indirect enum SplitLayout: Equatable, Sendable {
    case pane(String)
    case split(SplitAxis, [SplitLayout], [Double])

    public static let maxPanes = 4
    /// The smallest share a child gets (less when its split has more than 6 children,
    /// which 4 panes never make).
    public static let minFraction = 0.15
    /// The pane id of the empty pane waiting for the command bar (never saved).
    public static let placeholderID = "usun-placeholder-pane"

    /// The tabs in reading order: depth first, left to right, top to bottom.
    public var tabIDs: [String] {
        switch self {
        case .pane(let id): return [id]
        case .split(_, let children, _): return children.flatMap(\.tabIDs)
        }
    }

    public var paneCount: Int { tabIDs.count }

    public func contains(_ tabID: String) -> Bool { tabIDs.contains(tabID) }

    /// `tabIDs` side by side with equal shares. Repeated ids are dropped (the first stays)
    /// and at most `maxPanes` are used. One tab: just its pane; none: nil.
    public static func row(_ tabIDs: [String]) -> SplitLayout? {
        let ids = Array(unique(tabIDs).prefix(maxPanes))
        guard let first = ids.first else { return nil }
        guard ids.count > 1 else { return .pane(first) }
        return .split(.row, ids.map { .pane($0) }, Array(repeating: 1 / Double(ids.count), count: ids.count))
    }

    /// `ids` without repeats, in order.
    private static func unique(_ ids: [String]) -> [String] {
        var seen = Set<String>()
        return ids.filter { seen.insert($0).inserted }
    }

    // MARK: Arrangements

    /// The simple layouts the split's header offers.
    public enum Arrangement: CaseIterable, Sendable {
        case sideBySide, stacked, grid
    }

    /// The same panes, in reading order, with equal shares. A grid has two columns and an
    /// odd last pane as wide as both; it needs 3 panes or more (nil).
    public func arranged(_ arrangement: Arrangement) -> SplitLayout? {
        let ids = tabIDs
        guard ids.count > 1 else { return nil }
        func line(_ axis: SplitAxis, _ children: [SplitLayout]) -> SplitLayout {
            .split(axis, children, Array(repeating: 1 / Double(children.count), count: children.count))
        }
        switch arrangement {
        case .sideBySide: return line(.row, ids.map { .pane($0) })
        case .stacked: return line(.column, ids.map { .pane($0) })
        case .grid:
            guard ids.count > 2 else { return nil }
            return line(.column, stride(from: 0, to: ids.count, by: 2).map { start in
                let pair = ids[start..<min(start + 2, ids.count)].map { SplitLayout.pane($0) }
                return pair.count == 1 ? pair[0] : line(.row, pair)
            })
        }
    }

    /// The arrangement its panes are in, whatever their shares; nil: another one.
    public var arrangement: Arrangement? {
        Arrangement.allCases.first { arranged($0)?.hasSamePlaces(as: self) == true }
    }

    // MARK: Changing

    /// The layout with `tabID` beside pane `paneID` on `edge`. In a parent of the same
    /// axis it joins as a sibling and the pane's share is halved between them; otherwise
    /// the pane becomes a split of two halves. Nil for a full layout, an unknown pane or a
    /// tab already in it.
    public func inserting(_ tabID: String, beside paneID: String, edge: SplitEdge) -> SplitLayout? {
        guard paneCount < Self.maxPanes, contains(paneID), !contains(tabID) else { return nil }
        return inserted(tabID, beside: paneID, edge: edge)
    }

    private func inserted(_ tabID: String, beside paneID: String, edge: SplitEdge) -> SplitLayout {
        switch self {
        case .pane(let id):
            let pair: [SplitLayout] = edge.isBefore ? [.pane(tabID), .pane(id)] : [.pane(id), .pane(tabID)]
            return .split(edge.axis, pair, [0.5, 0.5])
        case .split(let axis, var children, var fractions):
            guard let index = children.firstIndex(where: { $0.contains(paneID) }) else { return self }
            if children[index] == .pane(paneID), axis == edge.axis {
                let half = fractions[index] / 2
                fractions[index] = half
                let at = edge.isBefore ? index : index + 1
                children.insert(.pane(tabID), at: at)
                fractions.insert(half, at: at)
                return .split(axis, children, Self.clamped(fractions))
            }
            children[index] = children[index].inserted(tabID, beside: paneID, edge: edge)
            return .split(axis, children, fractions)
        }
    }

    /// The layout without `tabID`: its share goes to its siblings in proportion, a split
    /// left with one child becomes that child, and a child split of the same axis as its
    /// parent is merged into it. Nil when nothing is left; unchanged if it isn't there.
    public func removing(_ tabID: String) -> SplitLayout? {
        switch self {
        case .pane(let id):
            return id == tabID ? nil : self
        case .split(let axis, let children, let fractions):
            guard contains(tabID) else { return self }
            var kept: [(SplitLayout, Double)] = []
            for (child, share) in zip(children, fractions) {
                if let child = child.removing(tabID) { kept.append((child, share)) }
            }
            if kept.isEmpty { return nil }
            if kept.count == 1 { return kept[0].0 }
            return Self.flattened(axis, kept)
        }
    }

    /// A child split of the same axis is spliced into its parent, its shares scaled.
    private static func flattened(_ axis: SplitAxis, _ items: [(SplitLayout, Double)]) -> SplitLayout {
        var children: [SplitLayout] = []
        var shares: [Double] = []
        let total = items.reduce(0) { $0 + $1.1 }
        for (child, share) in items {
            let normalized = total > 0 ? share / total : 1 / Double(items.count)
            if case .split(let childAxis, let grandchildren, let childShares) = child, childAxis == axis {
                children += grandchildren
                shares += childShares.map { $0 * normalized }
            } else {
                children.append(child)
                shares.append(normalized)
            }
        }
        return .split(axis, children, clamped(shares))
    }

    /// The layout with its pane `tabID` moved beside pane `paneID` on `edge`; beside itself
    /// means that edge of the whole split. Nil if it isn't there or nothing would move.
    public func moving(_ tabID: String, beside paneID: String, edge: SplitEdge) -> SplitLayout? {
        guard contains(tabID), contains(paneID), let rest = removing(tabID) else { return nil }
        let moved = tabID == paneID ? rest.addingAtEdge(tabID, edge) : rest.inserting(tabID, beside: paneID, edge: edge)
        guard let moved, !moved.hasSamePlaces(as: self) else { return nil }
        return moved
    }

    private func addingAtEdge(_ tabID: String, _ edge: SplitEdge) -> SplitLayout {
        let isRow = if case .split(edge.axis, _, _) = self { true } else { false }
        // In a split of the same axis the pane gets an equal share; else half.
        let share = isRow ? 1 / Double(childCount + 1) : 0.5
        let items: [(SplitLayout, Double)] = [(.pane(tabID), share), (self, 1 - share)]
        return Self.flattened(edge.axis, edge.isBefore ? items : items.reversed())
    }

    private var childCount: Int {
        if case .split(_, let children, _) = self { return children.count }
        return 1
    }

    /// The same panes in the same places, whatever their shares.
    private func hasSamePlaces(as other: SplitLayout) -> Bool {
        switch (self, other) {
        case (.pane(let a), .pane(let b)): return a == b
        case (.split(let axis, let a, _), .split(let otherAxis, let b, _)):
            return axis == otherAxis && a.count == b.count && zip(a, b).allSatisfy { $0.hasSamePlaces(as: $1) }
        default: return false
        }
    }

    /// The child at `path` (indices from the root; [] is the root itself), or nil.
    public func child(at path: [Int]) -> SplitLayout? {
        guard let first = path.first else { return self }
        guard case .split(_, let children, _) = self, children.indices.contains(first) else { return nil }
        return children[first].child(at: Array(path.dropFirst()))
    }

    /// Moves the divider between children `index` and `index + 1` of the split at `path`
    /// by `delta` (a share of that split's length). Both sides keep at least the minimum.
    public func movingDivider(at path: [Int], index: Int, by delta: Double) -> SplitLayout {
        changingSplit(at: path) { children, fractions in
            guard delta.isFinite, index >= 0, index + 1 < fractions.count else { return }
            let pair = fractions[index] + fractions[index + 1]
            let least = Self.least(count: fractions.count)
            let left = min(max(fractions[index] + delta, least), pair - least)
            fractions[index] = left
            fractions[index + 1] = pair - left
        }
    }

    /// Gives every child of the split at `path` the same share (a double-click on a divider).
    public func equalizing(at path: [Int]) -> SplitLayout {
        changingSplit(at: path) { children, fractions in
            fractions = Array(repeating: 1 / Double(children.count), count: children.count)
        }
    }

    private func changingSplit(at path: [Int], _ change: (inout [SplitLayout], inout [Double]) -> Void) -> SplitLayout {
        guard case .split(let axis, var children, var fractions) = self else { return self }
        guard let first = path.first else {
            change(&children, &fractions)
            return .split(axis, children, fractions)
        }
        guard children.indices.contains(first) else { return self }
        children[first] = children[first].changingSplit(at: Array(path.dropFirst()), change)
        return .split(axis, children, fractions)
    }

    /// The tab `offset` places from `tabID` in reading order, or nil past either end.
    public func neighbor(of tabID: String, offset: Int) -> String? {
        let ids = tabIDs
        guard let index = ids.firstIndex(of: tabID), ids.indices.contains(index + offset) else { return nil }
        return ids[index + offset]
    }

    /// The layout with exactly the tabs of `ids` that fit: panes not in `ids` are removed,
    /// and ids missing from it are added at the end (right of the last pane), up to
    /// `maxPanes`. If none of its panes is kept, a row of the first `maxPanes` ids. The
    /// result may be a single pane, or leave out ids beyond `maxPanes`; the caller must
    /// clear the split of those tabs. Repeated ids count once.
    public func repaired(keeping allIDs: [String]) -> SplitLayout? {
        let ids = Self.unique(allIDs)
        let wanted = Set(ids)
        var layout: SplitLayout? = self
        for id in tabIDs where !wanted.contains(id) {
            layout = layout?.removing(id)
        }
        guard var result = layout else { return Self.row(Array(ids.prefix(Self.maxPanes))) }
        for id in ids where !result.contains(id) {
            guard let last = result.tabIDs.last, let grown = result.inserting(id, beside: last, edge: .right) else { break }
            result = grown
        }
        return result
    }

    // MARK: Shares

    private static func least(count: Int) -> Double {
        min(minFraction, 1 / Double(max(count, 1)))
    }

    /// Positive shares summing to 1, each at least `least(count:)`: small ones are raised,
    /// and the others give up the difference in proportion to what they have above it.
    static func clamped(_ shares: [Double]) -> [Double] {
        guard !shares.isEmpty else { return shares }
        let least = least(count: shares.count)
        let positive = shares.map { max($0, 0) }
        let total = positive.reduce(0, +)
        var result = total > 0 ? positive.map { $0 / total } : Array(repeating: 1 / Double(shares.count), count: shares.count)
        let deficit = result.reduce(0) { $0 + max(least - $1, 0) }
        guard deficit > 0 else { return result }
        let room = result.reduce(0) { $0 + max($1 - least, 0) }
        result = result.map { $0 < least ? least : $0 - ($0 - least) / room * deficit }
        return result
    }

    // MARK: JSON

    /// `{"pane":"<id>"}` or `{"axis":"row","children":[…],"fractions":[…]}`.
    public var json: String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let data = (try? encoder.encode(Node(self))) ?? Data()
        return String(decoding: data, as: UTF8.self)
    }

    /// Nil unless `json` is a valid layout: at most `maxPanes` panes, no empty or
    /// placeholder pane id, every split has 2 or more children and one positive share per
    /// child, and no tab appears twice. A split inside a split of the same axis is merged.
    public init?(json: String) {
        guard let node = try? JSONDecoder().decode(Node.self, from: Data(json.utf8)),
              let layout = node.layout else { return nil }
        let ids = layout.tabIDs
        guard Set(ids).count == ids.count, ids.count <= Self.maxPanes else { return nil }
        self = layout
    }

    private struct Node: Codable {
        var pane: String?
        var axis: SplitAxis?
        var children: [Node]?
        var fractions: [Double]?

        init(_ layout: SplitLayout) {
            switch layout {
            case .pane(let id):
                pane = id
            case .split(let axis, let children, let fractions):
                self.axis = axis
                self.children = children.map(Node.init)
                self.fractions = fractions
            }
        }

        var layout: SplitLayout? {
            if let pane {
                guard axis == nil, children == nil, fractions == nil,
                      !pane.isEmpty, pane != SplitLayout.placeholderID else { return nil }
                return .pane(pane)
            }
            guard let axis, let children, let fractions, children.count >= 2, fractions.count == children.count,
                  fractions.allSatisfy({ $0 > 0 && $0.isFinite }) else { return nil }
            let layouts = children.compactMap(\.layout)
            guard layouts.count == children.count else { return nil }
            return SplitLayout.flattened(axis, Array(zip(layouts, fractions)))
        }
    }
}
