# Usun Browser — Plan 4: Split View Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Two to four tabs of one Profile shown side by side or stacked (a nested tree), saved across relaunches, shown as one Arc-style row in the sidebar.

**Spec:** `docs/superpowers/specs/2026-12-15-usun-browser-split-view-design.md` (read it first).

**Architecture:**
- **UsunCore:**
  - `SplitLayout` is a pure tree with JSON. `SplitFrames` turns a layout into pane and divider rectangles and finds drop edges.
  - `SplitRecord` is a split. Schema v5 adds a `splits` table and `tabs.split_id`.
  - `TabList` keeps one row per split: its **lead** tab sits in Pinned or Today like any tab, and the other tabs of the split are kept aside and copy the lead's section, folder and position. Moving, folders, ⌘1–9 and drag and drop therefore keep working on rows, unchanged. `all` lists every tab (a split's in reading order), which is what is saved.
- **App:**
  - `SplitContentView` lays out one `PaneView` per pane: a card with its own page, docked DevTools and crash panel, plus the dividers.
  - `WindowState` gains the split operations and a pending (placeholder) pane that the command bar fills.
  - `SidebarView` draws a split's lead row as a `SplitRow`.

**Spec refinement (decided while planning, 2026-12-15):** spec §3.5 and §3.6 described `.split` list items and per-operation store calls. Tabs are already saved as one snapshot per Profile (`BrowserStore.replaceOpenTabs`), so the split operations live in `TabList` and the snapshot gains `splits`. The behaviour is the same. The spec's §3.3 invariants hold, except that a split's tabs share the lead's position instead of taking consecutive ones (the layout JSON keeps their order).

**Tech Stack:** Swift 6 UsunCore (SQLite3, Foundation, CoreGraphics), XCTest; Swift 5 app (AppKit + SwiftUI); smoke tests (`scripts/smoke.sh`).

**Builds on:** Plans 1–3B, 5A and 2C (all on `main`). Read before starting:
- `Packages/UsunCore/Sources/UsunCore/{Models,TabList,TabArchiver,BrowserStore}.swift`
- `App/Sources/{WindowState,BrowserWindowController,DevToolsSettings,SidebarView,SidebarPeek,ProfileSlide,FolderRow,CommandBarModel,MainMenu,SmokeRunner}.swift`

**Commands:**
- Unit tests: `make test`, which runs `cd Packages/UsunCore && swift test`. One class: `cd Packages/UsunCore && swift test --filter SplitLayoutTests`.
- App build: `make build`. Smoke: `SMOKE_ONLY=split-view make smoke`.
- The build tools are project-local (`vendor/tools`); never use `brew`.

---

## File map

| File | Change |
|---|---|
| `Packages/UsunCore/Sources/UsunCore/SplitLayout.swift` | **new**: `SplitAxis`, `SplitEdge`, `SplitLayout` (tree, operations, JSON) |
| `Packages/UsunCore/Sources/UsunCore/SplitFrames.swift` | **new**: pane and divider frames, drop edge |
| `Packages/UsunCore/Sources/UsunCore/Models.swift` | `SplitRecord`; `TabRecord.splitID` |
| `Packages/UsunCore/Sources/UsunCore/BrowserStore.swift` | schema v5, `splits(profileID:)`, the snapshot with splits, `splitProblem` |
| `Packages/UsunCore/Sources/UsunCore/TabList.swift` | splits: leads and members, split operations |
| `Packages/UsunCore/Sources/UsunCore/TabArchiver.swift` | a split archives as a whole |
| `Packages/UsunCore/Sources/UsunCore/SmokeConfig.swift` | scenarios `split-view-write`, `split-view-check` |
| `Packages/UsunCore/Tests/UsunCoreTests/{SplitLayoutTests,SplitFramesTests,SchemaV5Tests,TabListSplitTests}.swift` | **new** |
| `Packages/UsunCore/Tests/UsunCoreTests/{TabArchiverTests,SchemaV4Tests,SmokeConfigTests}.swift` | extended |
| `App/Sources/WindowSession.swift`, `App/Sources/ProfileSlide.swift`, `App/Sources/SmokeRunner.swift` | load splits with the tabs |
| `App/Sources/WindowState.swift` | saving splits, split operations, pending pane |
| `App/Sources/SplitContentView.swift` | **new**: `SplitContentView`, `PaneView`, `PlaceholderPane`, `DropOverlayView` |
| `App/Sources/BrowserWindowController.swift` | shows the layout, pane focus clicks, menu actions, pick mode |
| `App/Sources/CommandBarModel.swift` | `CommandBarMode.pickForPane`, the commands |
| `App/Sources/MainMenu.swift` | ⌘D, ⇧⌘D, ⌥⌘←/→, Separate Tabs; Toggle Dock becomes ⌥⇧⌘D |
| `App/Sources/SplitRow.swift` | **new**: the sidebar row (live and peek) |
| `App/Sources/SidebarView.swift`, `App/Sources/SidebarPeek.swift` | draw split rows; a drag start shows the drop overlay |
| `scripts/smoke.sh`, `CHANGELOG.md`, `README.md`, the design spec | docs and the smoke run |

---

### Task 1: `SplitLayout`

**Files:**
- Create: `Packages/UsunCore/Sources/UsunCore/SplitLayout.swift`
- Test: `Packages/UsunCore/Tests/UsunCoreTests/SplitLayoutTests.swift`

- [ ] **Step 1: Write the failing tests**

```swift
import XCTest
@testable import UsunCore

final class SplitLayoutTests: XCTestCase {
    /// "a", "row(a b)", "row(a column(b c))", fractions left out.
    private func describe(_ layout: SplitLayout?) -> String {
        guard let layout else { return "nil" }
        switch layout {
        case .pane(let id): return id
        case .split(let axis, let children, _):
            return "\(axis.rawValue)(\(children.map { describe($0) }.joined(separator: " ")))"
        }
    }

    private func fractions(_ layout: SplitLayout?) -> [Double] {
        if case .split(_, _, let fractions) = layout { return fractions }
        return []
    }

    func testSplittingAPaneMakesTwoHalves() {
        let layout = SplitLayout.pane("a").inserting("b", beside: "a", edge: .right)
        XCTAssertEqual(describe(layout), "row(a b)")
        XCTAssertEqual(fractions(layout), [0.5, 0.5])
        XCTAssertEqual(describe(SplitLayout.pane("a").inserting("b", beside: "a", edge: .left)), "row(b a)")
        XCTAssertEqual(describe(SplitLayout.pane("a").inserting("b", beside: "a", edge: .top)), "column(b a)")
        XCTAssertEqual(describe(SplitLayout.pane("a").inserting("b", beside: "a", edge: .bottom)), "column(a b)")
    }

    func testTheSameAxisJoinsAsASiblingAndHalvesThePane() {
        let layout = SplitLayout.pane("a").inserting("b", beside: "a", edge: .right)?
            .inserting("c", beside: "b", edge: .right)
        XCTAssertEqual(describe(layout), "row(a b c)")
        XCTAssertEqual(fractions(layout), [0.5, 0.25, 0.25])
    }

    func testTheOtherAxisNests() {
        let layout = SplitLayout.pane("a").inserting("b", beside: "a", edge: .right)?
            .inserting("c", beside: "b", edge: .bottom)
        XCTAssertEqual(describe(layout), "row(a column(b c))")
        XCTAssertEqual(layout?.tabIDs, ["a", "b", "c"])
    }

    func testAtMostFourPanesAndNoDuplicates() {
        var layout: SplitLayout? = .pane("a")
        for id in ["b", "c", "d"] { layout = layout?.inserting(id, beside: "a", edge: .right) }
        XCTAssertEqual(layout?.paneCount, 4)
        XCTAssertNil(layout?.inserting("e", beside: "a", edge: .bottom), "a fifth pane is refused")
        XCTAssertNil(SplitLayout.pane("a").inserting("a", beside: "a", edge: .right), "a tab is never in two panes")
        XCTAssertNil(SplitLayout.pane("a").inserting("b", beside: "x", edge: .right), "no such pane")
    }

    func testSmallPanesAreKeptAtTheMinimum() {
        // a 0.5, then b and c take a quarter each; d halves c to 0.125, then everyone is clamped.
        let layout = SplitLayout.pane("a").inserting("b", beside: "a", edge: .right)?
            .inserting("c", beside: "b", edge: .right)?.inserting("d", beside: "c", edge: .right)
        let shares = fractions(layout)
        XCTAssertEqual(shares.reduce(0, +), 1, accuracy: 1e-9)
        XCTAssertTrue(shares.allSatisfy { $0 >= SplitLayout.minFraction - 1e-9 }, "\(shares)")
    }

    func testRemovingGivesTheShareToTheOthersAndCollapses() {
        let three = SplitLayout.split(.row, [.pane("a"), .pane("b"), .pane("c")], [0.5, 0.25, 0.25])
        let two = three.removing("b")
        XCTAssertEqual(describe(two), "row(a c)")
        XCTAssertEqual(fractions(two)[0], 0.5 / 0.75, accuracy: 1e-9)
        XCTAssertEqual(describe(two?.removing("c")), "a", "a split of one is its child")
        XCTAssertNil(SplitLayout.pane("a").removing("a"))
        XCTAssertEqual(three.removing("x"), three)
    }

    func testRemovingFlattensTheSameAxis() {
        // row(a column(row(b c) d)) minus d is row(a row(b c)): flattened to row(a b c).
        let layout = SplitLayout.split(.row, [
            .pane("a"),
            .split(.column, [.split(.row, [.pane("b"), .pane("c")], [0.5, 0.5]), .pane("d")], [0.5, 0.5]),
        ], [0.5, 0.5])
        let removed = layout.removing("d")
        XCTAssertEqual(describe(removed), "row(a b c)")
        XCTAssertEqual(fractions(removed), [0.5, 0.25, 0.25])
    }

    func testMovingADividerKeepsBothSidesAtTheMinimum() {
        let layout = SplitLayout.split(.row, [.pane("a"), .pane("b")], [0.5, 0.5])
        XCTAssertEqual(fractions(layout.movingDivider(at: [], index: 0, by: 0.2)), [0.7, 0.3])
        let far = fractions(layout.movingDivider(at: [], index: 0, by: 0.9))
        XCTAssertEqual(far[0], 0.85, accuracy: 1e-9)
        XCTAssertEqual(far[1], 0.15, accuracy: 1e-9)
        // A nested split: path [1] is the column on the right.
        let nested = SplitLayout.split(.row, [.pane("a"), .split(.column, [.pane("b"), .pane("c")], [0.5, 0.5])], [0.5, 0.5])
        XCTAssertEqual(fractions(nested.movingDivider(at: [1], index: 0, by: -0.1).child(at: [1])), [0.4, 0.6])
        XCTAssertEqual(nested.movingDivider(at: [7], index: 0, by: 0.1), nested, "a wrong path changes nothing")
    }

    func testEqualizing() {
        let layout = SplitLayout.split(.row, [.pane("a"), .pane("b"), .pane("c")], [0.6, 0.2, 0.2])
        let equal = fractions(layout.equalizing(at: []))
        XCTAssertEqual(equal.count, 3)
        for share in equal { XCTAssertEqual(share, 1.0 / 3, accuracy: 1e-9) }
    }

    func testReadingOrderNeighbours() {
        let layout = SplitLayout.split(.row, [.pane("a"), .split(.column, [.pane("b"), .pane("c")], [0.5, 0.5])], [0.5, 0.5])
        XCTAssertEqual(layout.neighbor(of: "a", offset: 1), "b")
        XCTAssertEqual(layout.neighbor(of: "c", offset: -1), "b")
        XCTAssertNil(layout.neighbor(of: "c", offset: 1), "no wrapping")
        XCTAssertNil(layout.neighbor(of: "a", offset: -1))
        XCTAssertNil(layout.neighbor(of: "x", offset: 1))
    }

    func testJSONRoundTripAndValidation() {
        let layout = SplitLayout.split(.row, [.pane("a"), .split(.column, [.pane("b"), .pane("c")], [0.3, 0.7])], [0.5, 0.5])
        XCTAssertEqual(SplitLayout(json: layout.json), layout)
        XCTAssertNil(SplitLayout(json: "nonsense"))
        XCTAssertNil(SplitLayout(json: #"{"axis":"row","children":[],"fractions":[]}"#), "empty split")
        XCTAssertNil(SplitLayout(json: #"{"axis":"row","children":[{"pane":"a"},{"pane":"b"}],"fractions":[1]}"#), "counts differ")
        XCTAssertNil(SplitLayout(json: #"{"axis":"row","children":[{"pane":"a"},{"pane":"b"}],"fractions":[1,0]}"#), "a share of 0")
        XCTAssertNil(SplitLayout(json: #"{"axis":"row","children":[{"pane":"a"},{"pane":"a"}],"fractions":[0.5,0.5]}"#), "a tab twice")
        XCTAssertNil(SplitLayout(json: #"{"axis":"diagonal","children":[{"pane":"a"},{"pane":"b"}],"fractions":[0.5,0.5]}"#))
    }

    func testRepairKeepsOnlyTheGivenTabsAndAddsMissingOnes() {
        let layout = SplitLayout.split(.row, [.pane("a"), .pane("gone"), .pane("b")], [0.4, 0.2, 0.4])
        XCTAssertEqual(describe(layout.repaired(keeping: ["a", "b", "new"])), "row(a b new)")
        XCTAssertEqual(describe(SplitLayout.pane("x").repaired(keeping: ["a", "b"])), "row(a b)", "nothing kept: a row")
        XCTAssertEqual(SplitLayout.pane("x").repaired(keeping: ["a", "b", "c", "d", "e"])?.paneCount, 4)
        XCTAssertNil(SplitLayout.pane("x").repaired(keeping: []))
        XCTAssertEqual(describe(SplitLayout.row(["a", "b", "c"])), "row(a b c)")
    }
}
```

- [ ] **Step 2: Run the tests and watch them fail**

Run: `cd Packages/UsunCore && swift test --filter SplitLayoutTests`
Expected: the build fails with "cannot find 'SplitLayout' in scope".

- [ ] **Step 3: Implement `SplitLayout.swift`**

```swift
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

    /// `tabIDs` side by side with equal shares (one tab: just its pane; none: nil).
    public static func row(_ tabIDs: [String]) -> SplitLayout? {
        guard let first = tabIDs.first else { return nil }
        guard tabIDs.count > 1 else { return .pane(first) }
        return .split(.row, tabIDs.map { .pane($0) }, Array(repeating: 1 / Double(tabIDs.count), count: tabIDs.count))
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
            guard index >= 0, index + 1 < fractions.count else { return }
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
    /// `maxPanes`. If none of its panes is kept, a row of the first `maxPanes` ids.
    public func repaired(keeping ids: [String]) -> SplitLayout? {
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
        let data = (try? JSONEncoder().encode(Node(self))) ?? Data()
        return String(decoding: data, as: UTF8.self)
    }

    /// Nil unless `json` is a valid layout: every split has 2 or more children, one
    /// positive share per child, and no tab appears twice.
    public init?(json: String) {
        guard let node = try? JSONDecoder().decode(Node.self, from: Data(json.utf8)),
              let layout = node.layout else { return nil }
        let ids = layout.tabIDs
        guard Set(ids).count == ids.count else { return nil }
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
            if let pane { return .pane(pane) }
            guard let axis, let children, let fractions, children.count >= 2, fractions.count == children.count,
                  fractions.allSatisfy({ $0 > 0 && $0.isFinite }) else { return nil }
            let layouts = children.compactMap(\.layout)
            guard layouts.count == children.count else { return nil }
            return .split(axis, layouts, SplitLayout.clamped(fractions))
        }
    }
}
```

- [ ] **Step 4: Run the tests and watch them pass**

Run: `cd Packages/UsunCore && swift test --filter SplitLayoutTests`
Expected: all of them pass. If `testSmallPanesAreKeptAtTheMinimum` or the fractions in `testTheSameAxisJoinsAsASiblingAndHalvesThePane` fail, check `clamped`. [0.5, 0.25, 0.25] needs no clamping, and must come back unchanged.

- [ ] **Step 5: Commit**

```bash
git add Packages/UsunCore/Sources/UsunCore/SplitLayout.swift Packages/UsunCore/Tests/UsunCoreTests/SplitLayoutTests.swift
git commit -m "feat(core): SplitLayout, the tree of a split view's panes"
```

---

### Task 2: `SplitFrames`

**Files:**
- Create: `Packages/UsunCore/Sources/UsunCore/SplitFrames.swift`
- Test: `Packages/UsunCore/Tests/UsunCoreTests/SplitFramesTests.swift`

- [ ] **Step 1: Write the failing tests**

```swift
import CoreGraphics
import XCTest
@testable import UsunCore

final class SplitFramesTests: XCTestCase {
    func testOnePaneFillsTheBounds() {
        let frames = SplitFrames.compute(.pane("a"), in: CGRect(x: 0, y: 0, width: 800, height: 600), gap: 6)
        XCTAssertEqual(frames.panes.map(\.tabID), ["a"])
        XCTAssertEqual(frames.panes[0].rect, CGRect(x: 0, y: 0, width: 800, height: 600))
        XCTAssertTrue(frames.dividers.isEmpty)
    }

    func testARowSharesTheWidthMinusTheGaps() {
        let layout = SplitLayout.split(.row, [.pane("a"), .pane("b")], [0.25, 0.75])
        let frames = SplitFrames.compute(layout, in: CGRect(x: 0, y: 0, width: 806, height: 600), gap: 6)
        XCTAssertEqual(frames.panes[0].rect, CGRect(x: 0, y: 0, width: 200, height: 600))
        XCTAssertEqual(frames.panes[1].rect, CGRect(x: 206, y: 0, width: 600, height: 600))
        XCTAssertEqual(frames.dividers.count, 1)
        let divider = frames.dividers[0]
        XCTAssertEqual(divider.rect, CGRect(x: 200, y: 0, width: 6, height: 600))
        XCTAssertEqual(divider.path, [])
        XCTAssertEqual(divider.index, 0)
        XCTAssertEqual(divider.axis, .row)
        XCTAssertEqual(divider.length, 800, "the split's length without gaps: a drag's points over this are its share")
    }

    func testAColumnStacksTopToBottomAndNestedPathsAreGiven() {
        // Top-left origin: the first child of a column is at the top (y = 0).
        let layout = SplitLayout.split(.row, [.pane("a"), .split(.column, [.pane("b"), .pane("c")], [0.5, 0.5])], [0.5, 0.5])
        let frames = SplitFrames.compute(layout, in: CGRect(x: 0, y: 0, width: 406, height: 206), gap: 6)
        XCTAssertEqual(frames.panes.map(\.tabID), ["a", "b", "c"])
        XCTAssertEqual(frames.panes[1].rect, CGRect(x: 206, y: 0, width: 200, height: 100))
        XCTAssertEqual(frames.panes[2].rect, CGRect(x: 206, y: 106, width: 200, height: 100))
        XCTAssertEqual(frames.dividers.map(\.path), [[], [1]])
        XCTAssertEqual(frames.dividers[1].rect, CGRect(x: 206, y: 100, width: 200, height: 6))
    }

    func testPaneAtAPoint() {
        let layout = SplitLayout.split(.row, [.pane("a"), .pane("b")], [0.5, 0.5])
        let frames = SplitFrames.compute(layout, in: CGRect(x: 0, y: 0, width: 206, height: 100), gap: 6)
        XCTAssertEqual(frames.pane(at: CGPoint(x: 10, y: 10)), "a")
        XCTAssertEqual(frames.pane(at: CGPoint(x: 150, y: 10)), "b")
        XCTAssertNil(frames.pane(at: CGPoint(x: 103, y: 10)), "the gap is a divider")
        XCTAssertEqual(frames.divider(at: CGPoint(x: 103, y: 10))?.index, 0)
    }

    func testDropEdgeIsTheNearestQuarter() {
        let rect = CGRect(x: 0, y: 0, width: 400, height: 200)
        XCTAssertEqual(SplitFrames.dropEdge(at: CGPoint(x: 20, y: 100), in: rect), .left)
        XCTAssertEqual(SplitFrames.dropEdge(at: CGPoint(x: 390, y: 100), in: rect), .right)
        XCTAssertEqual(SplitFrames.dropEdge(at: CGPoint(x: 200, y: 10), in: rect), .top, "top-left origin")
        XCTAssertEqual(SplitFrames.dropEdge(at: CGPoint(x: 200, y: 190), in: rect), .bottom)
        XCTAssertNil(SplitFrames.dropEdge(at: CGPoint(x: 200, y: 100), in: rect), "the middle is not an edge")
        XCTAssertNil(SplitFrames.dropEdge(at: CGPoint(x: 500, y: 100), in: rect))
        XCTAssertEqual(SplitFrames.dropEdge(at: CGPoint(x: 10, y: 10), in: rect), .left, "a corner: the nearer edge, relative to size")
    }
}
```

- [ ] **Step 2: Run the tests and watch them fail**

Run: `cd Packages/UsunCore && swift test --filter SplitFramesTests`
Expected: the build fails with "cannot find 'SplitFrames' in scope".

- [ ] **Step 3: Implement `SplitFrames.swift`**

```swift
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
                    let size = isLast ? max(full - start, 0) : (length * CGFloat(fractions[index])).rounded()
                    let childRect = axis == .row
                        ? CGRect(x: rect.minX + start, y: rect.minY, width: size, height: rect.height)
                        : CGRect(x: rect.minX, y: rect.minY + start, width: rect.width, height: size)
                    place(child, childRect, path + [index])
                    if !isLast {
                        let dividerRect = axis == .row
                            ? CGRect(x: rect.minX + start + size, y: rect.minY, width: gap, height: rect.height)
                            : CGRect(x: rect.minX, y: rect.minY + start + size, width: rect.width, height: gap)
                        dividers.append(Divider(path: path, index: index, axis: axis, rect: dividerRect, length: length))
                    }
                    start += size + gap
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
```

- [ ] **Step 4: Run the tests and watch them pass**

Run: `cd Packages/UsunCore && swift test --filter SplitFramesTests`
Expected: all of them pass.

- [ ] **Step 5: Commit**

```bash
git add Packages/UsunCore/Sources/UsunCore/SplitFrames.swift Packages/UsunCore/Tests/UsunCoreTests/SplitFramesTests.swift
git commit -m "feat(core): SplitFrames: pane and divider frames, drop edges"
```

---

### Task 3: `SplitRecord`, `TabRecord.splitID` and schema v5

**Files:**
- Modify: `Packages/UsunCore/Sources/UsunCore/Models.swift`, `Packages/UsunCore/Sources/UsunCore/BrowserStore.swift`
- Create: `Packages/UsunCore/Tests/UsunCoreTests/SchemaV5Tests.swift`
- Modify: `Packages/UsunCore/Tests/UsunCoreTests/SchemaV4Tests.swift` (only if it asserts `user_version == 4`: make it `BrowserStore.schemaVersion`)

- [ ] **Step 1: Add the models** (in `Models.swift`)

To `TabRecord`, add a stored property after `folderID`:

```swift
    /// The split the tab is shown in (`SplitRecord.id`), or nil. Never set for favorites
    /// or archived tabs.
    public var splitID: String?
```

Add `splitID: String? = nil` as the **last** parameter of `TabRecord.init` (every existing call keeps compiling) and assign it there.

Below `TabRecord`, add:

```swift
/// Two to four tabs of one profile shown together (spec 2026-12-15). Its tabs point at
/// it with `TabRecord.splitID`; `layout` places them.
public struct SplitRecord: Equatable, Sendable, Identifiable {
    public var id: String
    public var profileID: String
    public var layout: SplitLayout
    /// The pane that has the keyboard (shown selected in the sidebar).
    public var focusedTabID: String?

    public init(id: String = SplitRecord.newID(), profileID: String, layout: SplitLayout, focusedTabID: String? = nil) {
        self.id = id
        self.profileID = profileID
        self.layout = layout
        self.focusedTabID = focusedTabID
    }

    public static func newID() -> String { "s-" + UUID().uuidString.lowercased() }
}
```

- [ ] **Step 2: Write the failing store tests** (`SchemaV5Tests.swift`)

```swift
import XCTest
@testable import UsunCore

/// Schema v5 (Plan 4): splits.
final class SchemaV5Tests: XCTestCase {
    private let t0 = Date(timeIntervalSinceReferenceDate: 800_000_000.5)

    private func tempDir() throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: dir) }
        return dir
    }

    /// The v4 schema as Plan 2C left it (frozen here).
    private static let v4Schema = """
        CREATE TABLE profiles (
          id TEXT PRIMARY KEY, name TEXT NOT NULL, icon TEXT NOT NULL, color TEXT NOT NULL,
          position INTEGER NOT NULL,
          appearance TEXT NOT NULL DEFAULT 'dark' CHECK (appearance IN ('light', 'dark')),
          intensity REAL NOT NULL DEFAULT 0.25,
          grain REAL NOT NULL DEFAULT 0.3
        );
        CREATE TABLE settings (key TEXT PRIMARY KEY, value TEXT NOT NULL);
        CREATE TABLE folders (
          id TEXT PRIMARY KEY,
          profile_id TEXT NOT NULL REFERENCES profiles(id) ON DELETE CASCADE,
          parent_id TEXT REFERENCES folders(id) ON DELETE CASCADE,
          title TEXT NOT NULL, position INTEGER NOT NULL,
          is_open INTEGER NOT NULL DEFAULT 1 CHECK (is_open IN (0, 1))
        );
        CREATE TABLE tabs (
          id TEXT PRIMARY KEY,
          profile_id TEXT NOT NULL REFERENCES profiles(id) ON DELETE CASCADE,
          section TEXT NOT NULL CHECK (section IN ('favorite', 'pinned', 'today', 'archived')),
          position INTEGER NOT NULL, url TEXT NOT NULL, title TEXT NOT NULL, custom_title TEXT,
          last_active REAL NOT NULL, created REAL NOT NULL,
          folder_id TEXT REFERENCES folders(id) ON DELETE SET NULL
        );
        CREATE INDEX tabs_by_profile ON tabs (profile_id, section, position);
        CREATE TABLE history (
          id INTEGER PRIMARY KEY,
          profile_id TEXT NOT NULL REFERENCES profiles(id) ON DELETE CASCADE,
          url TEXT NOT NULL, title TEXT NOT NULL, visit_count INTEGER NOT NULL, last_visit REAL NOT NULL,
          UNIQUE (profile_id, url)
        );
        CREATE TABLE bookmarks (
          id TEXT PRIMARY KEY,
          profile_id TEXT NOT NULL REFERENCES profiles(id) ON DELETE CASCADE,
          url TEXT NOT NULL, title TEXT NOT NULL, created REAL NOT NULL,
          UNIQUE (profile_id, url)
        );
        PRAGMA user_version = 4;
        """

    func testAV4DatabaseMigratesToV5KeepingEverything() throws {
        let file = try tempDir().appendingPathComponent("app.sqlite")
        do {
            let db = try Database(path: file.path)
            try db.execute(Self.v4Schema)
            try db.execute("""
                INSERT INTO profiles (id, name, icon, color, position, appearance) VALUES ('personal', 'Personal', '⚡', '#00c2ff', 0, 'light');
                INSERT INTO folders VALUES ('F', 'personal', NULL, 'Work', 0, 0);
                INSERT INTO tabs VALUES ('t1', 'personal', 'pinned', 0, 'https://a.example/', 'A', NULL, 10, 10, 'F');
                INSERT INTO tabs VALUES ('t2', 'personal', 'today', 0, 'https://b.example/', 'B', 'Bee', 20, 20, NULL);
                INSERT INTO tabs VALUES ('t3', 'personal', 'archived', 0, 'https://c.example/', 'C', NULL, 30, 30, NULL);
                INSERT INTO settings VALUES ('selectedTab.personal', 't2');
                INSERT INTO history (profile_id, url, title, visit_count, last_visit) VALUES ('personal', 'https://a.example/', 'A', 2, 5);
                INSERT INTO bookmarks VALUES ('b1', 'personal', 'https://a.example/', 'A', 5);
                """)
        }
        let (store, backup) = try BrowserStore.open(at: file)
        XCTAssertNil(backup)
        XCTAssertEqual(try store.database.userVersion(), 5)
        let open = try store.openTabs(profileID: "personal")
        XCTAssertEqual(open.map(\.id), ["t1", "t2"])
        XCTAssertEqual(open[0].folderID, "F")
        XCTAssertEqual(open[1].customTitle, "Bee")
        XCTAssertTrue(open.allSatisfy { $0.splitID == nil })
        XCTAssertEqual(try store.archivedTabs(profileID: "personal").map(\.id), ["t3"])
        XCTAssertEqual(try store.folders(profileID: "personal").map(\.title), ["Work"])
        XCTAssertEqual(try store.profiles().first?.appearance, .light)
        XCTAssertEqual(try store.setting("selectedTab.personal"), "t2")
        XCTAssertEqual(try store.splits(profileID: "personal"), [])
        XCTAssertEqual(try store.bookmarks.isBookmarked(profileID: "personal", url: "https://a.example/"), true)
    }

    private func store() throws -> BrowserStore {
        let store = try BrowserStore(database: try Database(path: ":memory:"))
        try store.insertProfile(ProfileRecord.firstProfile)
        return store
    }

    private func tab(_ id: String, _ section: TabSection = .today, _ position: Int = 0, split: String? = nil) -> TabRecord {
        TabRecord(id: id, profileID: "personal", section: section, position: position,
                  url: "https://example.com/\(id)", lastActive: t0, created: t0, splitID: split)
    }

    func testSplitsAreSavedAndReadWithTheirTabs() throws {
        let store = try store()
        let layout = SplitLayout.split(.row, [.pane("b"), .split(.column, [.pane("a"), .pane("c")], [0.4, 0.6])], [0.3, 0.7])
        let split = SplitRecord(id: "s1", profileID: "personal", layout: layout, focusedTabID: "c")
        let tabs = [tab("a", .today, 0, split: "s1"), tab("b", .today, 0, split: "s1"), tab("c", .today, 0, split: "s1"), tab("d", .today, 1)]
        try store.replaceOpenTabs(profileID: "personal", with: tabs, folders: [], splits: [split])
        XCTAssertEqual(try store.splits(profileID: "personal"), [split])
        XCTAssertEqual(try store.openTabs(profileID: "personal").map(\.splitID), ["s1", "s1", "s1", nil])

        // A new snapshot without the split removes it and its tabs' links.
        try store.replaceOpenTabs(profileID: "personal", with: [tab("a"), tab("b", .today, 1)], folders: [], splits: [])
        XCTAssertEqual(try store.splits(profileID: "personal"), [])
    }

    func testArchivingTakesATabOutOfItsSplit() throws {
        let store = try store()
        let split = SplitRecord(id: "s1", profileID: "personal", layout: .split(.row, [.pane("a"), .pane("b"), .pane("c")], [0.4, 0.3, 0.3]))
        try store.replaceOpenTabs(profileID: "personal", with: [tab("a", split: "s1"), tab("b", split: "s1"), tab("c", split: "s1")],
                                  folders: [], splits: [split])
        var shrunk = split
        shrunk.layout = .split(.row, [.pane("a"), .pane("b")], [0.5, 0.5])
        try store.archive([tab("c", split: "s1")], keepingOpen: [tab("a", split: "s1"), tab("b", split: "s1")],
                          folders: [], splits: [shrunk], profileID: "personal")
        XCTAssertEqual(try store.archivedTabs(profileID: "personal").map(\.splitID), [nil])
        XCTAssertEqual(try store.splits(profileID: "personal"), [shrunk])
    }

    func testAnUnreadableLayoutBecomesARowOfItsTabs() throws {
        let store = try store()
        let split = SplitRecord(id: "s1", profileID: "personal", layout: .split(.row, [.pane("a"), .pane("b")], [0.5, 0.5]))
        try store.replaceOpenTabs(profileID: "personal", with: [tab("b", .today, 1, split: "s1"), tab("a", .today, 0, split: "s1")],
                                  folders: [], splits: [split])
        try store.database.query("UPDATE splits SET layout = 'garbage'")
        XCTAssertEqual(try store.splits(profileID: "personal").first?.layout, SplitLayout.row(["a", "b"]))
    }

    func testDeletingAProfileDeletesItsSplits() throws {
        let store = try store()
        let split = SplitRecord(id: "s1", profileID: "personal", layout: .split(.row, [.pane("a"), .pane("b")], [0.5, 0.5]))
        try store.replaceOpenTabs(profileID: "personal", with: [tab("a", split: "s1"), tab("b", split: "s1")], folders: [], splits: [split])
        try store.deleteProfile(id: "personal")
        XCTAssertEqual(try store.database.query("SELECT COUNT(*) AS n FROM splits").first?.integer("n"), 0)
    }

    func testSplitChecks() {
        let split = SplitRecord(id: "s1", profileID: "personal", layout: .split(.row, [.pane("a"), .pane("b")], [0.5, 0.5]))
        XCTAssertNil(BrowserStore.splitProblem([split], tabs: [tab("a", split: "s1"), tab("b", split: "s1")], profileID: "personal"))
        XCTAssertNotNil(BrowserStore.splitProblem([split], tabs: [tab("a", split: "s1")], profileID: "personal"), "one tab")
        XCTAssertNotNil(BrowserStore.splitProblem([], tabs: [tab("a", split: "s1")], profileID: "personal"), "unknown split")
        XCTAssertNotNil(BrowserStore.splitProblem([split], tabs: [tab("a", .favorite, split: "s1"), tab("b", split: "s1")],
                                                  profileID: "personal"), "a favorite")
        XCTAssertNotNil(BrowserStore.splitProblem([split, split], tabs: [tab("a", split: "s1"), tab("b", split: "s1")],
                                                  profileID: "personal"), "duplicate ids")
        var other = split
        other.profileID = "p-other"
        XCTAssertNotNil(BrowserStore.splitProblem([other], tabs: [tab("a", split: "s1"), tab("b", split: "s1")], profileID: "personal"))
    }
}
```

Check that `BrowserStore.deleteProfile` and `insertProfile` are named as used above, and that `ProfileRecord.firstProfile` has id `personal`. Both are in `BrowserStore.swift` and `Models.swift`. Adjust the test if a name differs.

- [ ] **Step 3: Run the tests and watch them fail**

Run: `cd Packages/UsunCore && swift test --filter SchemaV5Tests`
Expected: the build fails on `splits(profileID:)`, the `splits:` arguments and `splitProblem`.

- [ ] **Step 4: Implement schema v5 and the snapshot** (in `BrowserStore.swift`)

1. Set `static let schemaVersion = 5`. In `migrate()`, after the `if version < 4 { … }` block, add:

```swift
            if version < 5 {
                try addSplits()
            }
```

2. Add, after `addFoldersAndFavorites()`:

```swift
    /// Schema v5: split views. A split is deleted with its profile; deleting a split
    /// clears its tabs' `split_id`. Safe to run again.
    private func addSplits() throws {
        try database.execute("""
            CREATE TABLE IF NOT EXISTS splits (
              id TEXT PRIMARY KEY,
              profile_id TEXT NOT NULL REFERENCES profiles(id) ON DELETE CASCADE,
              layout TEXT NOT NULL,
              focused_tab_id TEXT
            );
            CREATE INDEX IF NOT EXISTS splits_by_profile ON splits (profile_id);
            """)
        if !(try columns(of: "tabs").contains("split_id")) {
            try database.execute("ALTER TABLE tabs ADD COLUMN split_id TEXT REFERENCES splits(id) ON DELETE SET NULL")
        }
    }
```

3. Add, after `folders(profileID:)`:

```swift
    /// The profile's splits. A layout that can't be read becomes a row of the tabs that
    /// point at the split, in position order (logged); `TabList` repairs the rest.
    public func splits(profileID: String) throws -> [SplitRecord] {
        let rows = try database.query("SELECT * FROM splits WHERE profile_id = ? ORDER BY rowid", [.text(profileID)])
        var splits: [SplitRecord] = []
        for row in rows {
            guard let id = row.text("id") else { continue }
            var layout = row.text("layout").flatMap(SplitLayout.init(json:))
            if layout == nil {
                NSLog("Usun: a split's layout could not be read; it was rebuilt from its tabs")
                let ids = try database.query(
                    "SELECT id FROM tabs WHERE split_id = ? ORDER BY position, id", [.text(id)]
                ).compactMap { $0.text("id") }
                layout = SplitLayout.row(Array(ids.prefix(SplitLayout.maxPanes)))
            }
            guard let layout else { continue }
            splits.append(SplitRecord(id: id, profileID: profileID, layout: layout, focusedTabID: row.text("focused_tab_id")))
        }
        return splits
    }
```

4. Replace the body of `replaceOpenTabs(profileID:with:folders:)` with a call to a new four-argument version, and add that version:

```swift
    public func replaceOpenTabs(profileID: String, with tabs: [TabRecord], folders: [FolderRecord]) throws {
        try replaceOpenTabs(profileID: profileID, with: tabs, folders: folders, splits: [])
    }

    /// Replaces the profile's open tabs, its folders and its splits in one transaction;
    /// archived tabs are kept. Preconditions as `folderProblem` and `splitProblem` say.
    /// Throws, changing nothing, if an id is taken by another profile's row or an archived tab.
    public func replaceOpenTabs(profileID: String, with tabs: [TabRecord], folders: [FolderRecord],
                                splits: [SplitRecord]) throws {
        Self.checkOpen(tabs, profileID: profileID)
        if let problem = Self.folderProblem(folders, tabs: tabs, profileID: profileID)
            ?? Self.splitProblem(splits, tabs: tabs, profileID: profileID) {
            preconditionFailure(problem)
        }
        try database.transaction {
            try database.query(
                "DELETE FROM tabs WHERE profile_id = ? AND section != 'archived'", [.text(profileID)]
            )
            try database.query("DELETE FROM folders WHERE profile_id = ?", [.text(profileID)])
            try database.query("DELETE FROM splits WHERE profile_id = ?", [.text(profileID)])
            for folder in Self.parentsFirst(folders) {
                try database.query("""
                    INSERT INTO folders (id, profile_id, parent_id, title, position, is_open)
                    VALUES (?, ?, ?, ?, ?, ?)
                    """, [
                        .text(folder.id), .text(folder.profileID), folder.parentID.map { .text($0) } ?? .null,
                        .text(folder.title), .integer(Int64(folder.position)), .integer(folder.isOpen ? 1 : 0),
                    ])
            }
            for split in splits {
                try database.query(
                    "INSERT INTO splits (id, profile_id, layout, focused_tab_id) VALUES (?, ?, ?, ?)",
                    [.text(split.id), .text(split.profileID), .text(split.layout.json),
                     split.focusedTabID.map { .text($0) } ?? .null]
                )
            }
            for tab in tabs {
                try insert(tab)
            }
        }
    }

    /// Why `splits` can't be saved with `tabs` as the profile's, or nil if they can: ids
    /// unique, every split the profile's with at least 2 of `tabs` in it, and every tab's
    /// split one of `splits`, never on a favorite.
    static func splitProblem(_ splits: [SplitRecord], tabs: [TabRecord], profileID: String) -> String? {
        let ids = Set(splits.map(\.id))
        guard ids.count == splits.count else { return "duplicate split ids" }
        var counts: [String: Int] = [:]
        for tab in tabs {
            guard let splitID = tab.splitID else { continue }
            if !ids.contains(splitID) { return "tab \(tab.id)'s split \(splitID) is not saved with it" }
            if tab.section == .favorite { return "favorite \(tab.id) is in a split" }
            counts[splitID, default: 0] += 1
        }
        for split in splits {
            if split.profileID != profileID { return "split \(split.id) belongs to profile \(split.profileID)" }
            if counts[split.id, default: 0] < 2 { return "split \(split.id) has fewer than 2 tabs" }
        }
        return nil
    }
```

5. Archiving: add a public overload with `splits`. Make the existing `folders:` overload pass `splits: []`, and thread `splits` through the private `archive` function:

```swift
    public func archive(_ tabs: [TabRecord], keepingOpen open: [TabRecord], folders: [FolderRecord],
                        profileID: String) throws {
        try archive(tabs, keepingOpen: open, folders: .some(folders), splits: [], profileID: profileID)
    }

    /// As above, also replacing the profile's splits with `splits` (the window's, after the
    /// archived tabs left them).
    public func archive(_ tabs: [TabRecord], keepingOpen open: [TabRecord], folders: [FolderRecord],
                        splits: [SplitRecord], profileID: String) throws {
        try archive(tabs, keepingOpen: open, folders: .some(folders), splits: splits, profileID: profileID)
    }
```

In the private `archive(_:keepingOpen:folders:profileID:)`:
- rename it to take `splits: [SplitRecord]` after `folders`, and update the one-argument public overload to pass `splits: []`;
- in the loop, add `archived.splitID = nil`;
- replace `try replaceOpenTabs(profileID: profileID, with: open, folders: folders)` with `try replaceOpenTabs(profileID: profileID, with: open, folders: folders, splits: splits)`.

6. `insert(_:)` writes `split_id`: add it to the column list, add an 11th `?`, and add `tab.splitID.map { .text($0) } ?? .null` as the last value. In `tab(_ row:)`, pass `splitID: row.text("split_id")`.

7. In `SchemaV4Tests.swift`, if any assertion compares `userVersion()` with the literal `4`, change it to `BrowserStore.schemaVersion`.

- [ ] **Step 5: Run the whole suite**

Run: `make test`
Expected: everything passes. The v3 migration tests still pass, because they now migrate to v5.

- [ ] **Step 6: Commit**

```bash
git add Packages/UsunCore
git commit -m "feat(core): schema v5: splits saved with the tabs"
```

---

### Task 4: Splits in `TabList`

**Files:**
- Modify: `Packages/UsunCore/Sources/UsunCore/TabList.swift`
- Create: `Packages/UsunCore/Tests/UsunCoreTests/TabListSplitTests.swift`

- [ ] **Step 1: Write the failing tests**

```swift
import XCTest
@testable import UsunCore

final class TabListSplitTests: XCTestCase {
    private let t0 = Date(timeIntervalSinceReferenceDate: 800_000_000)

    private func tab(_ id: String, _ section: TabSection = .today, _ position: Int = 0,
                     in folder: String? = nil, split: String? = nil) -> TabRecord {
        TabRecord(id: id, profileID: "personal", section: section, position: position, folderID: folder,
                  url: "https://example.com/\(id)", lastActive: t0, created: t0, splitID: split)
    }

    /// Today a, b, c, d; Pinned p0, [F: f0].
    private func sample() -> TabList {
        TabList([
            tab("a", .today, 0), tab("b", .today, 1), tab("c", .today, 2), tab("d", .today, 3),
            tab("p0", .pinned, 0), tab("f0", .pinned, 0, in: "F"), tab("fav", .favorite, 0),
        ], folders: [FolderRecord(id: "F", profileID: "personal", title: "F", position: 1)])
    }

    /// Every tab of a split has its split's id, the lead's section, folder and position;
    /// rows are dense; `all` lists each tab once.
    private func assertConsistent(_ list: TabList, file: StaticString = #filePath, line: UInt = #line) {
        let ids = list.all.map(\.id)
        XCTAssertEqual(Set(ids).count, ids.count, "a tab listed twice", file: file, line: line)
        for split in list.splits {
            let tabs = split.layout.tabIDs.compactMap { list.tab(id: $0) }
            XCTAssertEqual(tabs.count, split.layout.paneCount, file: file, line: line)
            XCTAssertGreaterThanOrEqual(tabs.count, 2, file: file, line: line)
            XCTAssertTrue(tabs.allSatisfy { $0.splitID == split.id }, file: file, line: line)
            XCTAssertEqual(Set(tabs.map(\.section)).count, 1, file: file, line: line)
            XCTAssertEqual(Set(tabs.map(\.position)).count, 1, file: file, line: line)
            XCTAssertEqual(Set(tabs.map { $0.folderID ?? "" }).count, 1, file: file, line: line)
            XCTAssertEqual(list.slots.filter { $0.splitID == split.id }.count, 1, "one row per split", file: file, line: line)
        }
        XCTAssertEqual(list.today.map(\.position), Array(list.today.indices), file: file, line: line)
    }

    func testSplittingTwoTabsMakesOneRow() {
        var list = sample()
        XCTAssertTrue(list.insert("c", beside: "a", edge: .right))
        XCTAssertEqual(list.today.map(\.id), ["a", "b", "d"], "c left its row; a's row is the split")
        let split = list.split(containing: "c")
        XCTAssertEqual(split?.layout.tabIDs, ["a", "c"])
        XCTAssertEqual(split?.focusedTabID, "c")
        XCTAssertEqual(list.split(containing: "a"), split)
        XCTAssertEqual(list.all.map(\.id), ["fav", "p0", "f0", "a", "c", "b", "d"])
        assertConsistent(list)
    }

    func testFavoritesTheSameTabAndAFullSplitAreRefused() {
        var list = sample()
        XCTAssertFalse(list.insert("fav", beside: "a", edge: .right))
        XCTAssertFalse(list.insert("a", beside: "fav", edge: .right))
        XCTAssertFalse(list.insert("a", beside: "a", edge: .right))
        XCTAssertFalse(list.insert("zz", beside: "a", edge: .right))
        XCTAssertTrue(list.insert("b", beside: "a", edge: .right))
        XCTAssertTrue(list.insert("c", beside: "b", edge: .bottom))
        XCTAssertTrue(list.insert("d", beside: "c", edge: .right))
        XCTAssertFalse(list.insert("p0", beside: "a", edge: .left), "4 panes")
        XCTAssertFalse(list.insert("b", beside: "a", edge: .left), "already in that split")
        assertConsistent(list)
    }

    func testAPinnedSplitInAFolderMovesAsOne() {
        var list = sample()
        XCTAssertTrue(list.insert("a", beside: "f0", edge: .right))
        XCTAssertEqual(list.tab(id: "a")?.section, .pinned)
        XCTAssertEqual(list.tab(id: "a")?.folderID, "F")
        XCTAssertEqual(list.items(inFolder: "F"), [.tab("f0")], "one row")
        // Moving the row (by any of its tabs) moves the split.
        list.moveTab(id: "a", toFolder: nil, index: 0)
        XCTAssertEqual(list.items(inFolder: nil).first, .tab("f0"))
        XCTAssertNil(list.tab(id: "a")?.folderID)
        list.move(id: "f0", to: .today, index: 0)
        XCTAssertEqual(list.tab(id: "a")?.section, .today)
        XCTAssertEqual(list.split(containing: "a")?.layout.tabIDs, ["f0", "a"])
        assertConsistent(list)
    }

    func testAddingToFavoritesIsRefusedForASplit() {
        var list = sample()
        list.insert("b", beside: "a", edge: .right)
        list.move(id: "b", to: .favorite, index: 0)
        XCTAssertNotEqual(list.tab(id: "b")?.section, .favorite)
        assertConsistent(list)
    }

    func testRemovingATabShrinksThenEndsTheSplit() {
        var list = sample()
        list.insert("b", beside: "a", edge: .right)
        list.insert("c", beside: "b", edge: .right)
        XCTAssertEqual(list.remove(id: "a")?.splitID, nil, "the removed record is no longer in a split")
        XCTAssertEqual(list.split(containing: "b")?.layout.tabIDs, ["b", "c"])
        XCTAssertEqual(list.today.count, 2, "the split's row (now led by another tab) and d")
        assertConsistent(list)
        list.remove(id: "c")
        XCTAssertTrue(list.splits.isEmpty)
        XCTAssertNil(list.tab(id: "b")?.splitID)
        XCTAssertEqual(list.today.map(\.id), ["b", "d"])
        assertConsistent(list)
    }

    func testRemoveFromSplitPutsTheTabRightAfterIt() {
        var list = sample()
        list.insert("c", beside: "a", edge: .right)
        list.insert("d", beside: "c", edge: .right)
        list.removeFromSplit("c")
        XCTAssertEqual(list.today.map(\.id), ["a", "c", "b"])
        XCTAssertEqual(list.split(containing: "a")?.layout.tabIDs, ["a", "d"])
        // Taking out the lead keeps the split's row where it was.
        list.removeFromSplit("a")
        XCTAssertTrue(list.splits.isEmpty)
        XCTAssertEqual(list.today.map(\.id), ["d", "a", "c", "b"])
        assertConsistent(list)
    }

    func testSeparateTabsKeepsReadingOrder() {
        var list = sample()
        list.insert("c", beside: "b", edge: .left)   // row(c b): b leads, c reads first
        list.insert("d", beside: "b", edge: .bottom)  // row(c column(b d))
        let id = list.split(containing: "b")!.id
        list.dissolveSplit(id: id)
        XCTAssertTrue(list.splits.isEmpty)
        XCTAssertEqual(list.today.map(\.id), ["a", "c", "b", "d"])
        XCTAssertTrue(list.all.allSatisfy { $0.splitID == nil })
        assertConsistent(list)
    }

    func testMovingATabFromOneSplitToAnother() {
        var list = sample()
        list.insert("b", beside: "a", edge: .right)
        list.insert("d", beside: "c", edge: .right)
        XCTAssertTrue(list.insert("b", beside: "d", edge: .bottom))
        XCTAssertNil(list.tab(id: "a")?.splitID, "a's split ended")
        XCTAssertEqual(list.split(containing: "b")?.layout.tabIDs, ["c", "d", "b"])
        assertConsistent(list)
    }

    func testFocusLayoutAndUpdates() {
        var list = sample()
        list.insert("b", beside: "a", edge: .right)
        let id = list.split(containing: "a")!.id
        list.setSplitFocus(id: id, tabID: "a")
        XCTAssertEqual(list.split(id: id)?.focusedTabID, "a")
        list.setSplitFocus(id: id, tabID: "zz")
        XCTAssertEqual(list.split(id: id)?.focusedTabID, "a", "not a pane: ignored")
        let wider = SplitLayout.split(.row, [.pane("a"), .pane("b")], [0.7, 0.3])
        list.setSplitLayout(id: id, wider)
        XCTAssertEqual(list.split(id: id)?.layout, wider)
        list.setSplitLayout(id: id, .split(.row, [.pane("a"), .pane("x")], [0.5, 0.5]))
        XCTAssertEqual(list.split(id: id)?.layout, wider, "other tabs: ignored")
        list.update(id: "b") { $0.title = "Bee"; $0.splitID = nil; $0.section = .pinned }
        XCTAssertEqual(list.tab(id: "b")?.title, "Bee")
        XCTAssertEqual(list.tab(id: "b")?.splitID, id, "update never changes the split")
        assertConsistent(list)
    }

    func testShortcutsNeighboursAndSelectionTreatASplitAsOneRow() {
        var list = sample()
        list.insert("b", beside: "a", edge: .right)    // focus b
        // Rows: fav, p0, f0, [a b], c, d
        XCTAssertEqual(list.tab(forShortcut: 4)?.id, "b", "the split's focused tab")
        XCTAssertEqual(list.tab(forShortcut: 5)?.id, "c")
        XCTAssertEqual(list.neighbor(of: "a", offset: 1)?.id, "c")
        XCTAssertEqual(list.neighbor(of: "c", offset: -1)?.id, "b")
        XCTAssertEqual(list.selectionAfterRemoving(id: "b"), "a", "the other pane")
        XCTAssertEqual(list.selectionAfterRemoving(id: "c"), "d")
    }

    func testRemovingAFolderRemovesItsSplitsAndAllTheirTabs() {
        var list = sample()
        list.insert("a", beside: "f0", edge: .right)
        let removed = list.removeFolder(id: "F")
        XCTAssertEqual(Set(removed), ["f0", "a"])
        XCTAssertTrue(list.splits.isEmpty)
        XCTAssertNil(list.tab(id: "a"))
        assertConsistent(list)
    }

    func testLoadingRepairsSplits() {
        let good = SplitRecord(id: "s1", profileID: "personal", layout: .split(.row, [.pane("a"), .pane("gone"), .pane("b")], [0.3, 0.3, 0.4]),
                               focusedTabID: "gone")
        let lonely = SplitRecord(id: "s2", profileID: "personal", layout: .split(.row, [.pane("c"), .pane("x")], [0.5, 0.5]))
        let list = TabList([
            tab("a", .pinned, 0, split: "s1"), tab("b", .today, 3, split: "s1"), tab("extra", .today, 4, split: "s1"),
            tab("c", .today, 1, split: "s2"), tab("fav", .favorite, 0, split: "s1"), tab("u", .today, 2, split: "nope"),
        ], splits: [good, lonely])
        let split = list.split(id: "s1")
        XCTAssertEqual(split?.layout.tabIDs, ["a", "b", "extra"], "missing panes dropped, unlisted tabs added")
        XCTAssertEqual(split?.focusedTabID, "a")
        XCTAssertEqual(list.tab(id: "b")?.section, .pinned, "the lead (pinned first) decides the section")
        XCTAssertNil(list.split(id: "s2"), "a split of one tab ends")
        XCTAssertNil(list.tab(id: "c")?.splitID)
        XCTAssertNil(list.tab(id: "fav")?.splitID, "favorites are never in splits")
        XCTAssertNil(list.tab(id: "u")?.splitID)
        assertConsistent(list)
    }

    func testAllRoundTripsThroughTheStoreShape() {
        var list = sample()
        list.insert("c", beside: "a", edge: .bottom)
        let reloaded = TabList(list.all, folders: list.folders, splits: list.splits)
        XCTAssertEqual(reloaded.all.map(\.id), list.all.map(\.id))
        XCTAssertEqual(reloaded.splits, list.splits)
        XCTAssertNil(BrowserStore.splitProblem(list.splits, tabs: list.all, profileID: "personal"))
    }
}
```

- [ ] **Step 2: Run the tests and watch them fail**

Run: `cd Packages/UsunCore && swift test --filter TabListSplitTests`
Expected: the build fails (no `splits:`, `insert(_:beside:edge:)`, `slots` and so on).

- [ ] **Step 3: Implement the splits in `TabList.swift`**

3a. Doc comment: add to the type's comment: *"A split (2–4 tabs shown together) is one row: its **lead** tab is in Pinned or Today like any tab, and its other tabs (`members`) are kept aside with the lead's section, folder and position. `slots` are the rows; `all` lists every tab, a split's in reading order. Operations given a member's id act on its split's row."*

3b. Stored properties, after `folders`:

```swift
    /// The splits, each with 2–4 tabs, one of which leads its row.
    public private(set) var splits: [SplitRecord] = []
    /// The tabs of splits other than their leads, by id.
    private var members: [String: TabRecord] = [:]
```

3c. Replace `init`:

```swift
    /// Archived tabs in `tabs` are ignored (they are not in the sidebar). Broken references
    /// are repaired: a tab in a missing folder, or a folder whose parent is missing or that
    /// is part of a cycle, goes to the top level; a split keeps only its tabs (at most 4,
    /// never favorites), and one left with fewer than 2 ends.
    public init(_ tabs: [TabRecord] = [], folders: [FolderRecord] = [], splits: [SplitRecord] = []) {
        var plain: [TabRecord] = []
        var groups: [String: [TabRecord]] = [:]
        let known = Set(splits.map(\.id))
        for var tab in tabs where tab.section != .archived {
            if let splitID = tab.splitID, known.contains(splitID), tab.section != .favorite {
                groups[splitID, default: []].append(tab)
            } else {
                tab.splitID = nil
                plain.append(tab)
            }
        }
        var seen: Set<String> = []
        for var split in splits where seen.insert(split.id).inserted {
            let group = (groups[split.id] ?? []).sorted { Self.rowOrder($0) < Self.rowOrder($1) }
            let layout = split.layout.repaired(keeping: group.map(\.id))
            let inLayout = Set(layout?.tabIDs ?? [])
            let kept = group.filter { inLayout.contains($0.id) }
            let unsplit = { (tab: TabRecord) -> TabRecord in var tab = tab; tab.splitID = nil; return tab }
            plain += group.filter { !inLayout.contains($0.id) }.map(unsplit)
            guard let layout, kept.count >= 2 else {
                plain += kept.map(unsplit)
                continue
            }
            split.layout = layout
            if !(split.focusedTabID.map(layout.contains) ?? false) { split.focusedTabID = layout.tabIDs.first }
            plain.append(kept[0])
            for member in kept.dropFirst() { members[member.id] = member }
            self.splits.append(split)
        }
        favorites = plain.filter { $0.section == .favorite }.sorted { $0.position < $1.position }
        pinned = plain.filter { $0.section == .pinned }
        today = plain.filter { $0.section == .today }.sorted { $0.position < $1.position }
        self.folders = folders
        normalize()
    }

    /// Pinned before Today, then by position: the lead is a split's first tab in this order.
    private static func rowOrder(_ tab: TabRecord) -> (Int, Int) {
        (tab.section == .pinned ? 0 : 1, tab.position)
    }
```

3d. Accessors. Replace `all`, `tab(id:)`, and add the rest:

```swift
    /// Every tab in sidebar order: Favorites, Pinned depth-first, then Today; a split's
    /// tabs in reading order at its row.
    public var all: [TabRecord] { favorites + pinned.flatMap(expanded) + today.flatMap(expanded) }

    /// The rows: Favorites, Pinned depth-first, Today; a split is its lead.
    public var slots: [TabRecord] { favorites + pinned + today }

    public func tab(id: String) -> TabRecord? {
        favorites.first { $0.id == id } ?? pinned.first { $0.id == id } ?? today.first { $0.id == id } ?? members[id]
    }

    public func split(id: String) -> SplitRecord? {
        splits.first { $0.id == id }
    }

    public func split(containing tabID: String) -> SplitRecord? {
        tab(id: tabID)?.splitID.flatMap { split(id: $0) }
    }

    /// The split's tabs in reading order.
    public func tabs(inSplit id: String) -> [TabRecord] {
        split(id: id).map { $0.layout.tabIDs.compactMap { tab(id: $0) } } ?? []
    }

    private func expanded(_ row: TabRecord) -> [TabRecord] {
        guard let split = row.splitID.flatMap({ split(id: $0) }) else { return [row] }
        return split.layout.tabIDs.compactMap { $0 == row.id ? row : members[$0] }
    }

    /// The row's tab: a member's lead, else the tab itself.
    private func rowID(of tabID: String) -> String {
        guard let splitID = members[tabID]?.splitID, let lead = leadID(of: splitID) else { return tabID }
        return lead
    }

    private func leadID(of splitID: String) -> String? {
        (pinned + today).first { $0.splitID == splitID }?.id
    }

    /// What choosing a row shows: a split's focused tab, else the row's tab.
    private func shown(_ row: TabRecord) -> TabRecord {
        guard let id = row.splitID.flatMap({ split(id: $0) })?.focusedTabID, let tab = tab(id: id) else { return row }
        return tab
    }
```

3e. Rows: rename the current `remove(id:)` body into `private mutating func removeRow(_ id: String) -> TabRecord?` (unchanged code), and make `remove` split-aware:

```swift
    /// Removes a tab. A tab in a split leaves it first (the split shrinks or ends).
    @discardableResult
    public mutating func remove(id: String) -> TabRecord? {
        if let splitID = tab(id: id)?.splitID { takeOutOfSplit(id, splitID: splitID) }
        return removeRow(id)
    }
```

In `add(_:after:)`, after `tab.folderID = nil`, add `tab.splitID = nil`.

In `move(id:to:index:)`, first line: `let id = rowID(of: id)`. After the precondition, add `if section == .favorite, tab(id: id)?.splitID != nil { return }  // favorites are never in splits`.

In `moveTab(id:toFolder:index:)`, first line: `let id = rowID(of: id)`.

**Important:** inside `move(id:to:index:)` and `moveTab(id:toFolder:index:)`, replace their calls to `remove(id:)` with `removeRow(id)`. Moving a split's row must not take its lead out of the split (the public `remove` does that).

`update(id:_:)`: add a final branch `else if let member = members[id] { members[id] = Self.updated(member, change) }`. In `updated`, add `copy.splitID = tab.splitID`.

`removeFolder(id:)`: replace the two lines computing and removing pinned tabs with:

```swift
        let removedRows = pinned.filter { $0.folderID.map { removed.contains($0) } ?? false }
        let tabIDs = removedRows.flatMap { expanded($0).map(\.id) }
        let removedSplits = Set(removedRows.compactMap(\.splitID))
        pinned.removeAll { $0.folderID.map { removed.contains($0) } ?? false }
        members = members.filter { !removedSplits.contains($0.value.splitID ?? "") }
        splits.removeAll { removedSplits.contains($0.id) }
```

3f. Order: replace `tab(forShortcut:)`, `neighbor(of:offset:)` and `selectionAfterRemoving(id:)`:

```swift
    /// ⌘1…⌘8 pick that row in sidebar order; ⌘9 always picks the last one. A split's row
    /// gives its focused tab.
    public func tab(forShortcut number: Int) -> TabRecord? {
        let rows = slots
        guard !rows.isEmpty, (1...9).contains(number) else { return nil }
        if number == 9 { return rows.last.map(shown) }
        return number <= rows.count ? shown(rows[number - 1]) : nil
    }

    /// The row `offset` places away from `id`'s row, wrapping around (a split's focused tab).
    public func neighbor(of id: String, offset: Int) -> TabRecord? {
        let rows = slots
        let rowID = rowID(of: id)
        guard let index = rows.firstIndex(where: { $0.id == rowID }) else { return nil }
        let count = rows.count
        return shown(rows[((index + offset) % count + count) % count])
    }

    /// The tab to select after closing `id`: in a split, the next pane (else the previous);
    /// otherwise the row below, else the row above.
    public func selectionAfterRemoving(id: String) -> String? {
        if let layout = split(containing: id)?.layout {
            return layout.neighbor(of: id, offset: 1) ?? layout.neighbor(of: id, offset: -1)
        }
        let rows = slots
        guard let index = rows.firstIndex(where: { $0.id == id }) else { return nil }
        if index + 1 < rows.count { return shown(rows[index + 1]).id }
        return index > 0 ? shown(rows[index - 1]).id : nil
    }
```

3g. The split operations (new `// MARK: Splits` section):

```swift
    // MARK: Splits

    /// Puts tab `tabID` beside pane `paneID` on `edge`. A pane on its own becomes a split;
    /// the tab leaves its row (or another split) and gets the focus. False, changing
    /// nothing, for favorites, unknown ids, a tab already in that split or a full split.
    @discardableResult
    public mutating func insert(_ tabID: String, beside paneID: String, edge: SplitEdge) -> Bool {
        guard tabID != paneID, let pane = tab(id: paneID), let moving = tab(id: tabID),
              pane.section != .favorite, moving.section != .favorite else { return false }
        if let splitID = moving.splitID, splitID == pane.splitID { return false }
        let base = pane.splitID.flatMap { split(id: $0) }?.layout ?? .pane(paneID)
        guard let layout = base.inserting(tabID, beside: paneID, edge: edge) else { return false }
        if let other = moving.splitID { takeOutOfSplit(tabID, splitID: other) }
        guard var record = removeRow(tabID) else { return false }
        let splitID: String
        if let existing = tab(id: paneID)?.splitID, let index = splits.firstIndex(where: { $0.id == existing }) {
            splits[index].layout = layout
            splits[index].focusedTabID = tabID
            splitID = existing
        } else {
            let split = SplitRecord(profileID: pane.profileID, layout: layout, focusedTabID: tabID)
            splits.append(split)
            splitID = split.id
            setRowSplitID(paneID, to: split.id)
        }
        record.splitID = splitID
        members[tabID] = record
        normalize()
        return true
    }

    /// "Remove from Split": the tab gets a row of its own right after the split's.
    public mutating func removeFromSplit(_ tabID: String) {
        guard let splitID = tab(id: tabID)?.splitID else { return }
        takeOutOfSplit(tabID, splitID: splitID)
    }

    /// "Separate Tabs": the split's tabs become rows of their own, in reading order,
    /// where the split's row was.
    public mutating func dissolveSplit(id: String) {
        guard let split = split(id: id), let leadID = leadID(of: id) else { return }
        let order = split.layout.tabIDs
        if let first = order.first, first != leadID, let firstRecord = members.removeValue(forKey: first),
           let lead = tab(id: leadID) {
            replaceRow(leadID, with: firstRecord)
            members[leadID] = lead
        }
        for tabID in order.dropFirst().reversed() {
            takeOutOfSplit(tabID, splitID: id)
        }
    }

    /// Divider moves: the same tabs in new places or shares (anything else is ignored).
    public mutating func setSplitLayout(id: String, _ layout: SplitLayout) {
        guard let index = splits.firstIndex(where: { $0.id == id }),
              layout.tabIDs.sorted() == splits[index].layout.tabIDs.sorted() else { return }
        splits[index].layout = layout
    }

    public mutating func setSplitFocus(id: String, tabID: String) {
        guard let index = splits.firstIndex(where: { $0.id == id }), splits[index].layout.contains(tabID) else { return }
        splits[index].focusedTabID = tabID
    }

    /// Takes `tabID` out of split `splitID`: it gets a row right after the split's (a lead
    /// hands the row to the next tab). A split left with one tab ends; that tab keeps the row.
    private mutating func takeOutOfSplit(_ tabID: String, splitID: String) {
        guard let index = splits.firstIndex(where: { $0.id == splitID }), let leadID = leadID(of: splitID),
              let remaining = splits[index].layout.removing(tabID) else { return }
        let nextFocus = splits[index].layout.neighbor(of: tabID, offset: 1) ?? splits[index].layout.neighbor(of: tabID, offset: -1)
        var leaving: TabRecord
        var rowID = leadID
        if tabID == leadID {
            guard let nextID = remaining.tabIDs.first(where: { members[$0] != nil }),
                  let next = members.removeValue(forKey: nextID), let lead = tab(id: leadID) else { return }
            leaving = lead
            replaceRow(leadID, with: next)
            rowID = nextID
        } else {
            guard let member = members.removeValue(forKey: tabID) else { return }
            leaving = member
        }
        leaving.splitID = nil
        if remaining.paneCount >= 2 {
            splits[index].layout = remaining
            if splits[index].focusedTabID == tabID { splits[index].focusedTabID = nextFocus }
        } else {
            splits.remove(at: index)
            setRowSplitID(rowID, to: nil)
        }
        insertRow(leaving, after: rowID)
    }

    /// Puts `record` in row `rowID`'s place (its section, folder and position).
    private mutating func replaceRow(_ rowID: String, with record: TabRecord) {
        func swap(_ rows: inout [TabRecord]) -> Bool {
            guard let index = rows.firstIndex(where: { $0.id == rowID }) else { return false }
            var record = record
            record.section = rows[index].section
            record.folderID = rows[index].folderID
            record.position = rows[index].position
            rows[index] = record
            return true
        }
        if !swap(&pinned) { _ = swap(&today) }
    }

    /// Adds `record` as a row right after row `rowID`, in its section and folder.
    private mutating func insertRow(_ record: TabRecord, after rowID: String) {
        var record = record
        guard let anchor = (pinned + today).first(where: { $0.id == rowID }) else {
            record.section = .today
            record.folderID = nil
            today.append(record)
            normalize()
            return
        }
        record.section = anchor.section
        record.folderID = anchor.folderID
        if anchor.section == .pinned {
            var siblings = items(inFolder: anchor.folderID)
            let index = (siblings.firstIndex(of: .tab(rowID)) ?? siblings.count - 1) + 1
            record.position = Int.max
            pinned.append(record)
            siblings.insert(.tab(record.id), at: min(index, siblings.count))
            place(siblings, in: anchor.folderID)
        } else {
            let index = (today.firstIndex { $0.id == rowID } ?? today.count - 1) + 1
            today.insert(record, at: min(index, today.count))
            normalize()
        }
    }

    private mutating func setRowSplitID(_ rowID: String, to splitID: String?) {
        if let index = pinned.firstIndex(where: { $0.id == rowID }) { pinned[index].splitID = splitID }
        if let index = today.firstIndex(where: { $0.id == rowID }) { today[index].splitID = splitID }
    }
```

3h. At the end of `normalize()`, call `syncMembers()`, and add:

```swift
    /// Members take their lead's section, folder and position; members without a lead,
    /// and splits without a lead, are dropped (only a bug could leave them).
    private mutating func syncMembers() {
        let leads = Dictionary((pinned + today).compactMap { tab in tab.splitID.map { ($0, tab) } },
                               uniquingKeysWith: { first, _ in first })
        for (id, member) in members {
            guard let splitID = member.splitID, let lead = leads[splitID] else {
                members[id] = nil
                continue
            }
            var copy = member
            copy.section = lead.section
            copy.folderID = lead.folderID
            copy.position = lead.position
            members[id] = copy
        }
        splits.removeAll { leads[$0.id] == nil }
    }
```

Also in `normalize()`, the favorites loop must clear `splitID` (`favorites[index].splitID = nil`). That is a safety net only: `move` refuses it.

- [ ] **Step 4: Run all the tests**

Run: `make test`
Expected: everything passes, including the old `TabListTests` and `TabListTreeTests`, since lists without splits behave as before. If an old test compares `TabList` values with `==`, it still holds: `members` and `splits` are empty there.

- [ ] **Step 5: Commit**

```bash
git add Packages/UsunCore
git commit -m "feat(core): TabList keeps splits as one row"
```

---

### Task 5: Archiving a split as a whole

**Files:**
- Modify: `Packages/UsunCore/Sources/UsunCore/TabArchiver.swift`
- Test: `Packages/UsunCore/Tests/UsunCoreTests/TabArchiverTests.swift` (add tests; create the file if it doesn't exist, with `import XCTest` and `@testable import UsunCore`)

- [ ] **Step 1: Write the failing tests**

```swift
    func testASplitArchivesOnlyWhenAllItsTabsAreIdleAndNoneIsSelected() {
        let now = Date(timeIntervalSinceReferenceDate: 900_000_000)
        let old = now.addingTimeInterval(-13 * 3600)
        let recent = now.addingTimeInterval(-3600)
        func tab(_ id: String, _ position: Int, _ date: Date) -> TabRecord {
            TabRecord(id: id, profileID: "personal", section: .today, position: position,
                      url: "https://example.com/\(id)", lastActive: date, created: date)
        }
        var list = TabList([tab("a", 0, old), tab("b", 1, old), tab("c", 2, recent), tab("d", 3, old)])
        list.insert("b", beside: "a", edge: .right)
        list.insert("d", beside: "c", edge: .right)
        XCTAssertEqual(Set(TabArchiver.idsToArchive(in: list, selectedID: nil, now: now)), ["a", "b"],
                       "c is recent, so its split stays")
        XCTAssertEqual(TabArchiver.idsToArchive(in: list, selectedID: "b", now: now), [], "a selected pane keeps its split")
    }
```

- [ ] **Step 2: Run the test and watch it fail**

Run: `cd Packages/UsunCore && swift test --filter TabArchiverTests`
Expected: FAIL. `d` is listed, because the old code looks at rows only, and the lead `c` is recent only by chance. Either way the result is wrong.

- [ ] **Step 3: Implement**

```swift
    public static func idsToArchive(
        in list: TabList,
        selectedID: String?,
        now: Date,
        interval: TimeInterval = defaultInterval
    ) -> [String] {
        list.today.flatMap { row -> [String] in
            let tabs = row.splitID.map { list.tabs(inSplit: $0) } ?? [row]
            let idle = tabs.allSatisfy { $0.id != selectedID && now.timeIntervalSince($0.lastActive) >= interval }
            return idle ? tabs.map(\.id) : []
        }
    }
```

Update the doc comment: "A split archives when all its tabs are idle and none is selected."

- [ ] **Step 4: Run the tests and watch them pass**

Run: `make test`. Expected: PASS.

- [ ] **Step 5: Commit**

```bash
git add Packages/UsunCore
git commit -m "feat(core): a Today split archives as a whole"
```

---

### Task 6: Load and save splits in the app

**Files:**
- Modify: `App/Sources/WindowSession.swift` (around line 162), `App/Sources/ProfileSlide.swift` (around line 99), `App/Sources/SmokeRunner.swift` (around line 420), `App/Sources/WindowState.swift`

- [ ] **Step 1: `WindowState` takes and saves splits**

- Add an init parameter `restoredSplits: [SplitRecord] = []` after `restoredFolders`, and build `TabList(restoredTabs, folders: restoredFolders, splits: restoredSplits)`.
- `saveNow()`: `try store.replaceOpenTabs(profileID: profileRecord.id, with: list.all, folders: list.folders, splits: list.splits)`
- `archive(_:)`: `try store.archive(records, keepingOpen: remainingList.all, folders: remainingList.folders, splits: remainingList.splits, profileID: profileRecord.id)`
- `addToFavorites`: guard `tab.splitID == nil` too.

- [ ] **Step 2: Pass the splits where tabs are restored**

- `WindowSession.swift`: next to `let restored = try store.openTabs(profileID: profileID)`, add `let splits = try store.splits(profileID: profileID)` and pass `restoredSplits: splits`.
- `ProfileSlide.swift`: `TabList(tabs, folders: (try? store.folders(profileID: id)) ?? [], splits: (try? store.splits(profileID: id)) ?? [])`.
- `SmokeRunner.swift` line ~420: the same `splits:` argument.

- [ ] **Step 3: Rows count, not tabs**

In `BrowserWindowController.validateMenuItem`, `usunNextTab`/`usunPreviousTab`: `return state.list.slots.count > 1`.

- [ ] **Step 4: Build and run the existing smoke tests**

Run: `make build && make smoke`
Expected: every existing scenario passes. Nothing makes a split yet, so this checks that the v5 schema and the new save path broke nothing.

- [ ] **Step 5: Commit**

```bash
git add App
git commit -m "feat(app): splits are loaded and saved with the tabs"
```

---

### Task 7: `WindowState` split operations

**Files:**
- Modify: `App/Sources/WindowState.swift`, `App/Sources/CommandBarModel.swift` (only the new mode)

- [ ] **Step 1: The new command bar mode** (`CommandBarModel.swift`)

```swift
enum CommandBarMode {
    case newTab
    case editCurrent
    /// Picks what an empty split pane shows (⌘D, ⇧⌘D).
    case pickForPane
}
```

Change `CommandBarModel.init` to take the mode: `init(session: WindowSession, mode: CommandBarMode, editing: TabViewModel?, commands: [CommandBarCommand])`, with `self.mode = mode` replacing the derived line. The "New Tab" badge on line ~121 stays for `.newTab` only. In the one call site (`BrowserWindowController.showCommandBar`), pass `mode: mode`. With `.editCurrent` and no selected tab, the old code fell back to new-tab behaviour: keep that by passing `mode: editing == nil && mode == .editCurrent ? .newTab : mode`.

Add the command ids:

```swift
    static let splitRight = "split-right"
    static let splitDown = "split-down"
    static let separateTabs = "separate-tabs"
```

- [ ] **Step 2: The split operations** (`WindowState.swift`, a new `// MARK: Split view` before `// MARK: History and bookmarks`)

```swift
    // MARK: Split view

    /// An empty pane waiting for the command bar's pick (⌘D, ⇧⌘D): beside `besideTabID`.
    struct PendingPane: Equatable {
        let besideTabID: String
        let edge: SplitEdge
    }

    @Published private(set) var pendingPane: PendingPane?

    /// The panes to show: the selected tab's split, or the selected tab alone, plus the
    /// pending pane (`SplitLayout.placeholderID`). Nil when no tab is selected.
    var shownLayout: SplitLayout? {
        guard let id = selectedID else { return nil }
        let layout = list.split(containing: id)?.layout ?? .pane(id)
        guard let pendingPane else { return layout }
        return layout.inserting(SplitLayout.placeholderID, beside: pendingPane.besideTabID, edge: pendingPane.edge) ?? layout
    }

    /// Whether the selected tab can be split: not a favorite, fewer than 4 panes, no pane
    /// already waiting.
    var canSplitSelected: Bool {
        guard !isShuttingDown, pendingPane == nil, let id = selectedID,
              let tab = list.tab(id: id), tab.section != .favorite else { return false }
        return (list.split(containing: id)?.layout.paneCount ?? 1) < SplitLayout.maxPanes
    }

    /// ⌘D (`.right`) or ⇧⌘D (`.bottom`): an empty pane beside the selected tab, and the
    /// command bar to fill it.
    func beginSplit(_ edge: SplitEdge) {
        guard canSplitSelected, let id = selectedID else { return }
        pendingPane = PendingPane(besideTabID: id, edge: edge)
        requestCommandBar(.pickForPane)
    }

    /// Esc, or the bar closed without a pick: the empty pane goes.
    func cancelPendingPane() {
        pendingPane = nil
    }

    /// An open tab of this profile picked for the empty pane: it moves there, focused.
    func fillPendingPane(withTab tabID: String) {
        guard let pending = pendingPane else { return }
        pendingPane = nil
        guard models[tabID] != nil, list.insert(tabID, beside: pending.besideTabID, edge: pending.edge) else { return }
        select(tabID)
        scheduleSave()
    }

    /// Anything else picked for the empty pane: a new tab with `url` there, focused.
    func fillPendingPane(withURL url: URL) {
        guard let pending = pendingPane else { return }
        pendingPane = nil
        guard let model = newTab(url: url, after: pending.besideTabID, select: false) else { return }
        list.insert(model.id, beside: pending.besideTabID, edge: pending.edge)
        select(model.id)
        scheduleSave()
    }

    /// A sidebar tab dropped on a pane's edge.
    func dropTab(_ tabID: String, beside paneID: String, edge: SplitEdge) {
        guard !isShuttingDown, list.insert(tabID, beside: paneID, edge: edge) else { return }
        select(tabID)
        scheduleSave()
    }

    /// ⌥⌘← / ⌥⌘→: the previous or next pane in reading order.
    func focusPane(offset: Int) {
        guard let id = selectedID, let next = list.split(containing: id)?.layout.neighbor(of: id, offset: offset) else { return }
        select(next)
    }

    func removeFromSplit(_ tabID: String) {
        list.removeFromSplit(tabID)
        scheduleSave()
    }

    /// "Separate Tabs": the split's tabs become separate rows; the focused one stays selected.
    func separateTabs(_ splitID: String) {
        list.dissolveSplit(id: splitID)
        scheduleSave()
    }

    /// "Close Split": closes each of its tabs (⇧⌘T reopens them one at a time).
    func closeSplit(_ splitID: String) {
        for tab in list.tabs(inSplit: splitID) {
            closeTab(tab.id)
        }
    }

    /// A divider was dragged or double-clicked.
    func resizeSplit(_ splitID: String, to layout: SplitLayout) {
        list.setSplitLayout(id: splitID, layout)
        scheduleSave()
    }
```

- [ ] **Step 3: Selecting a pane focuses it and loads its split**

In `select(_:)`, just before `onSelectionChange?(model)`, add:

```swift
        if let split = list.split(containing: id) {
            list.setSplitFocus(id: split.id, tabID: id)
            for other in split.layout.tabIDs where other != id {
                models[other]?.load(in: profile)
            }
        }
```

In `discard()` and `shutDown()`, set `pendingPane = nil`.

- [ ] **Step 4: Build**

Run: `make build`
Expected: it builds. `requestCommandBar(.pickForPane)` compiles, and the window handles that mode in Task 9.

- [ ] **Step 5: Commit**

```bash
git add App
git commit -m "feat(app): WindowState split operations and the empty pane"
```

---

### Task 8: `SplitContentView`: panes, dividers, focus

**Files:**
- Create: `App/Sources/SplitContentView.swift`
- Modify: `App/Sources/BrowserWindowController.swift`

- [ ] **Step 1: Write `SplitContentView.swift`**

```swift
import AppKit
import Combine
import SwiftUI
import UsunCore

/// One pane: an opaque rounded card with a tab's page and docked DevTools
/// (`TabContentView`), its crash panel and, when focused among several panes, a ring.
final class PaneView: NSView {
    let tabID: String
    private let content = TabContentView()
    private let crash: NSHostingView<CrashedTabPanel>
    private let ring = RingView()
    private weak var model: TabViewModel?
    private var sinks: [AnyCancellable] = []

    init(tabID: String) {
        self.tabID = tabID
        var reload: () -> Void = {}
        crash = NSHostingView(rootView: CrashedTabPanel { reload() })
        super.init(frame: .zero)
        reload = { [weak self] in self?.model?.tab?.reload() }
        crash.rootView = CrashedTabPanel { [weak self] in self?.model?.tab?.reload() }
        wantsLayer = true
        layer?.cornerRadius = 8
        layer?.masksToBounds = true
        layer?.backgroundColor = Theme.nsBackground.cgColor
        for view in [content, crash, ring] as [NSView] {
            view.frame = bounds
            view.autoresizingMask = [.width, .height]
            addSubview(view)
        }
        crash.isHidden = true
        ring.isHidden = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    /// Shows `model`'s page and follows its DevTools and crashes.
    func bind(_ model: TabViewModel?) {
        guard model !== self.model || sinks.isEmpty else { layOutTab(); return }
        self.model = model
        sinks = []
        layOutTab()
        guard let model else { return }
        sinks.append(model.$devToolsRevision.dropFirst().sink { [weak self] _ in
            DispatchQueue.main.async { self?.layOutTab() }
        })
        sinks.append(model.$isCrashed.sink { [weak self] crashed in self?.crash.isHidden = !crashed })
    }

    func layOutTab() {
        let tab = model?.tab
        content.show(page: tab?.view, devTools: tab?.dockedDevToolsView,
                     inspectedPageBounds: tab?.devToolsInspectedPageBounds ?? .zero)
        // The ring stays above the page, also when the page view was just added.
        addSubview(ring, positioned: .above, relativeTo: nil)
    }

    var showsFocusRing = false {
        didSet { ring.isHidden = !showsFocusRing }
    }

    /// Lets the page go: the next pane that shows the tab adds it to itself.
    func release() {
        sinks = []
        content.show(page: nil, devTools: nil, inspectedPageBounds: .zero)
    }
}

/// The focused pane's Astral Blue ring, drawn above the page; clicks go through it.
private final class RingView: NSView {
    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.cornerRadius = 8
        layer?.borderWidth = 1.5
        layer?.borderColor = NSColor(srgbRed: 0, green: 0xC2 / 255.0, blue: 1, alpha: 1).cgColor
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

/// The empty pane of ⌘D/⇧⌘D, until the command bar picks what it shows.
struct PlaceholderPane: View {
    var body: some View {
        VStack(spacing: 8) {
            Image(systemName: "rectangle.split.2x1")
                .font(.system(size: 26))
                .foregroundColor(Theme.muted)
            Text("Pick a tab or type an address")
                .font(Theme.ui(13))
                .foregroundColor(Theme.muted)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.background)
    }
}

/// The content area: the panes of `layout` (`SplitFrames`, top-left origin) and the gaps
/// between them, which are the dividers (drag to resize, double-click to equalize).
final class SplitContentView: NSView {
    static let gap = Theme.contentInset

    /// A divider drag ended, or a double-click equalized: the new layout.
    var onResize: ((SplitLayout) -> Void)?

    private(set) var layout: SplitLayout?
    private var focusedID: String?
    private var panes: [String: NSView] = [:]
    private(set) var frames = SplitFrames(panes: [], dividers: [])

    override var isFlipped: Bool { true }

    /// Shows `layout` (nil: nothing), its panes bound to `model(id)`.
    func show(layout: SplitLayout?, focusedID: String?, model: (String) -> TabViewModel?) {
        self.layout = layout
        self.focusedID = focusedID
        let ids = Set(layout?.tabIDs ?? [])
        for (id, view) in panes where !ids.contains(id) {
            (view as? PaneView)?.release()
            view.removeFromSuperview()
            panes[id] = nil
        }
        for id in layout?.tabIDs ?? [] {
            if panes[id] == nil {
                let view: NSView = id == SplitLayout.placeholderID
                    ? NSHostingView(rootView: PlaceholderPane())
                    : PaneView(tabID: id)
                if id == SplitLayout.placeholderID {
                    view.wantsLayer = true
                    view.layer?.cornerRadius = 8
                    view.layer?.masksToBounds = true
                }
                addSubview(view)
                panes[id] = view
            }
            (panes[id] as? PaneView)?.bind(model(id))
        }
        let several = (layout?.paneCount ?? 0) > 1
        for (id, view) in panes {
            (view as? PaneView)?.showsFocusRing = several && id == focusedID
        }
        needsLayout = true
        window?.invalidateCursorRects(for: self)
    }

    override func layout() {
        super.layout()
        guard let layout else { frames = SplitFrames(panes: [], dividers: []); return }
        frames = SplitFrames.compute(layout, in: bounds, gap: Self.gap)
        for pane in frames.panes {
            panes[pane.tabID]?.frame = pane.rect
        }
        window?.invalidateCursorRects(for: self)
    }

    /// The pane under a point in window coordinates.
    func pane(atWindowPoint point: NSPoint) -> String? {
        frames.pane(at: convert(point, from: nil))
    }

    func paneFrame(_ id: String) -> CGRect? {
        frames.panes.first { $0.tabID == id }?.rect
    }

    override func resetCursorRects() {
        for divider in frames.dividers {
            addCursorRect(divider.rect, cursor: divider.axis == .row ? .resizeLeftRight : .resizeUpDown)
        }
    }

    override func mouseDown(with event: NSEvent) {
        let start = convert(event.locationInWindow, from: nil)
        guard let layout, let divider = frames.divider(at: start) else { return super.mouseDown(with: event) }
        if event.clickCount == 2 {
            onResize?(layout.equalizing(at: divider.path))
            return
        }
        var current = layout
        while let next = window?.nextEvent(matching: [.leftMouseDragged, .leftMouseUp]) {
            let point = convert(next.locationInWindow, from: nil)
            let moved = divider.axis == .row ? point.x - start.x : point.y - start.y
            current = layout.movingDivider(at: divider.path, index: divider.index,
                                           by: divider.length > 0 ? Double(moved / divider.length) : 0)
            self.layout = current
            needsLayout = true
            layoutSubtreeIfNeeded()
            if next.type == .leftMouseUp { break }
        }
        onResize?(current)
    }
}
```

The crash panel's reload closure is set twice above. Keep only the `crash.rootView = …` assignment and initialize `crash` with `NSHostingView(rootView: CrashedTabPanel {})`. Drop the `reload` variable.

- [ ] **Step 2: Use it in the window** (`BrowserWindowController.swift`)

1. Replace `private let tabContent = TabContentView()` with `private let splitContent = SplitContentView()`. Delete the `crashPanel` property, its init, and its entry in the `for panel in [...]` loop (a pane has its own now). Delete `crashSink` and `devToolsSink`.
2. In `makeContent()`: the card moves into the panes. `webContainer` becomes a plain container: delete its `wantsLayer`, `cornerRadius`, `masksToBounds` and `backgroundColor` lines. Add `splitContent` where `tabContent` was (`frame = webContainer.bounds`, `autoresizingMask = [.width, .height]`). Give `emptyPanel` the card look: `emptyPanel.wantsLayer = true; emptyPanel.layer?.cornerRadius = 8; emptyPanel.layer?.masksToBounds = true`.
3. Replace `show(_:)` and `layOutTab(_:)` with:

```swift
    /// Shows the selected tab with its split (if any) and the empty pane (if any).
    private func show(_ model: TabViewModel?) {
        layOutPanes()
        emptyPanel.isHidden = model != nil
        // The window title (Window menu, Mission Control) follows the tab's title.
        window?.title = "Usun Browser"
        titleSink = model?.$record.map(\.displayTitle).removeDuplicates().sink { [weak self] title in
            self?.window?.title = title.isEmpty ? "Usun Browser" : title
        }
    }

    private func layOutPanes() {
        let state = self.state
        splitContent.show(layout: state.shownLayout, focusedID: state.selectedID) { state.model($0) }
    }
```

Keep `commandBar?.close()` at the top of `show` only when the selection changed to something other than what a pick-for-pane bar just filled. Simplest: `if commandBar?.model.mode != .pickForPane { commandBar?.close() }`. If `CommandBarController` doesn't expose its model, store the mode in a `private var commandBarMode: CommandBarMode?` set in `showCommandBar`.

4. In `bind(_:)`, follow the list and the empty pane:

```swift
        layoutSink = state.$list.map { _ in () }.merge(with: state.$pendingPane.map { _ in () })
            .receive(on: DispatchQueue.main)
            .sink { [weak self] in self?.layOutPanes() }
```

Add `private var layoutSink: AnyCancellable?`. `@Published` emits before the value changes, so `.receive(on:)` makes the read see the new value. Set `splitContent.onResize` once in `init` after `makeContent()`:

```swift
        splitContent.onResize = { [weak self] layout in
            guard let self, let id = self.state.selectedID, let split = self.state.list.split(containing: id) else { return }
            self.state.resizeSplit(split.id, to: layout)
        }
```

5. Focus by click. In `init`, after the swipe monitor:

```swift
        clickMonitor = NSEvent.addLocalMonitorForEvents(matching: .leftMouseDown) { [weak self] event in
            guard let self, event.window === self.window,
                  let id = self.splitContent.pane(atWindowPoint: event.locationInWindow),
                  id != SplitLayout.placeholderID, id != self.state.selectedID else { return event }
            self.state.select(id)
            return event
        }
```

Add `private var clickMonitor: Any?`, and remove it in `windowWillClose` like `swipeMonitor`.

6. The DevTools menu actions use `state.selected`, which is the focused pane: no change.

- [ ] **Step 3: Build and check by hand**

Run: `make build && make run`.
- One tab looks exactly as before: a rounded card with an inset.
- A crashed tab shows the crash panel (to test, open `chrome://crash` in a tab).
- DevTools docking still works (⌥⌘I, then dock bottom).

There's no split yet, so this checks that nothing regressed.

- [ ] **Step 4: Commit**

```bash
git add App
git commit -m "feat(app): SplitContentView: panes with their own cards, dividers, focus"
```

---

### Task 9: Making splits: menus, shortcuts, command bar

**Files:**
- Modify: `App/Sources/MainMenu.swift`, `App/Sources/BrowserWindowController.swift`

- [ ] **Step 1: Menu items** (`MainMenu.swift`, the View menu after "Hide Sidebar")

```swift
        view.addItem(.separator())
        view.addItem(item("Split Right", #selector(BrowserWindowController.usunSplitRight(_:)), "d"))
        view.addItem(item("Split Down", #selector(BrowserWindowController.usunSplitDown(_:)), "d", [.command, .shift]))
        view.addItem(item("Focus Previous Pane", #selector(BrowserWindowController.usunFocusPreviousPane(_:)),
                          String(UnicodeScalar(NSLeftArrowFunctionKey)!), [.command, .option]))
        view.addItem(item("Focus Next Pane", #selector(BrowserWindowController.usunFocusNextPane(_:)),
                          String(UnicodeScalar(NSRightArrowFunctionKey)!), [.command, .option]))
        view.addItem(item("Separate Tabs", #selector(BrowserWindowController.usunSeparateTabs(_:)), ""))
```

Change Toggle Dock's shortcut to `"d", [.command, .shift, .option]`. Update the comments that say ⇧⌘D for Toggle Dock: `BrowserWindowController.swift:475`, `AppDelegate.swift:192` and `SmokeRunner.swift:179,199`. The comments in `TabViewModel.swift:212` and `UBDevToolsClient.mm` are about DevTools' **own** ⇧⌘D inside the DevTools frontend: leave those.

- [ ] **Step 2: Actions and validation** (`BrowserWindowController.swift`)

```swift
    @objc func usunSplitRight(_ sender: Any?) { state.beginSplit(.right) }
    @objc func usunSplitDown(_ sender: Any?) { state.beginSplit(.bottom) }
    @objc func usunFocusPreviousPane(_ sender: Any?) { state.focusPane(offset: -1) }
    @objc func usunFocusNextPane(_ sender: Any?) { state.focusPane(offset: 1) }
    @objc func usunSeparateTabs(_ sender: Any?) {
        if let id = state.selectedID, let split = state.list.split(containing: id) { state.separateTabs(split.id) }
    }
```

In `validateMenuItem`:

```swift
        case #selector(usunSplitRight(_:)), #selector(usunSplitDown(_:)):
            return state.canSplitSelected && window?.attachedSheet == nil
        case #selector(usunFocusPreviousPane(_:)), #selector(usunFocusNextPane(_:)), #selector(usunSeparateTabs(_:)):
            return state.selectedID.flatMap { state.list.split(containing: $0) } != nil
```

- [ ] **Step 3: Pick mode in the command bar**

In `showCommandBar(_:)`:
- capture `let state = self.state` before building the bar;
- for `.pickForPane`, pass `commands: []` and `editing: nil`;
- in `bar.onClose`, add `if mode == .pickForPane { state.cancelPendingPane() }`.

In `choose(_:mode:editedTabID:)`, as the **first** lines, before `commandBar?.close()`:

```swift
        if mode == .pickForPane {
            pick(item)
            commandBar?.close()
            return
        }
```

Add:

```swift
    /// What the empty pane shows: a tab of this profile moves there; anything else opens
    /// in a new tab there (a favorite or another profile's tab: its address).
    private func pick(_ item: CommandBarItem) {
        let url: URL?
        switch item {
        case .openTab(let record) where record.profileID == state.profileRecord.id
            && state.model(record.id) != nil && state.list.tab(id: record.id)?.section != .favorite:
            state.fillPendingPane(withTab: record.id)
            focusPageSoon()
            return
        case .openTab(let record), .archivedTab(let record):
            url = URL(string: record.url)
        case .bookmark(let bookmark):
            url = URL(string: bookmark.url)
        case .history(let entry):
            url = URL(string: entry.url)
        case .go(let address), .search(_, let address):
            url = address
        case .command:
            url = nil
        }
        guard let url, url.scheme?.lowercased() != "mailto" else {
            if let url { NSWorkspace.shared.open(url) }
            state.cancelPendingPane()
            return
        }
        state.fillPendingPane(withURL: url)
        focusPageSoon()
    }
```

Add commands in `availableCommands()` when a tab is selected:

```swift
            if state.canSplitSelected {
                commands.append(CommandBarCommand(id: CommandBarCommandID.splitRight, title: "Split Right",
                                                  keywords: ["split", "side"], shortcut: "⌘D"))
                commands.append(CommandBarCommand(id: CommandBarCommandID.splitDown, title: "Split Down",
                                                  keywords: ["split", "stack"], shortcut: "⇧⌘D"))
            }
            if state.list.split(containing: selected.id) != nil {
                commands.append(CommandBarCommand(id: CommandBarCommandID.separateTabs, title: "Separate Tabs",
                                                  keywords: ["split", "unsplit"]))
            }
```

In `run(_:)`:
- the two split commands call `DispatchQueue.main.async { self.state.beginSplit(.right / .bottom) }`, asynchronously, so the bar that is closing doesn't close the new one;
- `separateTabs` calls `usunSeparateTabs(nil)`.

- [ ] **Step 4: Check by hand**

Run: `make build && make run`, then:
1. Open a page. Press ⌘D: an empty pane appears on the right and the command bar opens. Type an address and press Return: it loads in the right pane, and that pane gets the ring.
2. Press ⇧⌘D in the right pane: an empty pane opens below it. Press Esc: it goes away.
3. Press ⇧⌘D again and pick an open tab: it moves into the pane and leaves its sidebar row.
4. ⌥⌘← / ⌥⌘→ move the ring. Clicking a pane moves it too. ⌘L edits the focused pane's address.
5. Drag a divider; double-click it.
6. ⌘W closes the focused pane; at one pane the split ends.
7. Quit and relaunch: the split comes back.

- [ ] **Step 5: Commit**

```bash
git add App
git commit -m "feat(app): ⌘D/⇧⌘D split with the command bar; ⌥⌘←/→; Toggle Dock is ⌥⇧⌘D"
```

---

### Task 10: The split row in the sidebar

**Files:**
- Create: `App/Sources/SplitRow.swift`
- Modify: `App/Sources/SidebarView.swift`, `App/Sources/SidebarPeek.swift`, `App/Sources/ProfileSlide.swift`, `App/Sources/FolderRow.swift` (no change if `PinnedRow` needs none)

- [ ] **Step 1: Write `SplitRow.swift`**

```swift
import SwiftUI
import UsunCore

/// One pane of a split row: its icon and title.
struct SplitCellLabel: View {
    let icon: NSImage?
    let title: String
    let isFocused: Bool
    let showsFocus: Bool
    @Environment(\.themePalette) private var palette

    var body: some View {
        HStack(spacing: 5) {
            Group {
                if let icon {
                    Image(nsImage: icon).resizable().interpolation(.high)
                } else {
                    Image(systemName: "globe").foregroundColor(palette.secondaryText.color)
                }
            }
            .frame(width: 16, height: 16)
            Text(title)
                .lineLimit(1)
                .truncationMode(.tail)
                .foregroundColor(palette.primaryText.color)
        }
        .padding(.horizontal, 6)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .background {
            if showsFocus && isFocused {
                RoundedRectangle(cornerRadius: Theme.rowRadius - 2).fill(palette.selection.color)
            }
        }
    }
}

/// A split in the sidebar (spec 2026-12-15 §4.4): one row, a cell per pane in reading
/// order. A click on a cell shows the split with that pane focused.
struct SplitRow: View {
    struct Actions {
        var onSelect: (String) -> Void
        var onRemoveFromSplit: (String) -> Void
        var onSeparate: () -> Void
        var onCloseSplit: () -> Void
        var onMoveToFolder: (String?) -> Void
    }

    let split: SplitRecord
    /// The split's tabs in reading order, with their live models.
    let models: [TabViewModel]
    let isSelected: Bool
    let folders: [TabRowView.FolderChoice]
    let actions: Actions
    let selectionPill: Namespace.ID?

    @State private var hovering = false
    @Environment(\.themePalette) private var palette

    var body: some View {
        HStack(spacing: 2) {
            ForEach(models, id: \.id) { model in
                Cell(model: model, isFocused: split.focusedTabID == model.id, showsFocus: isSelected)
                    .contentShape(Rectangle())
                    .onTapGesture { actions.onSelect(model.id) }
                    .contextMenu {
                        Button("Remove from Split") { actions.onRemoveFromSplit(model.id) }
                        Button("Copy Link") {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(model.url, forType: .string)
                        }
                        Divider()
                        Button("Separate Tabs", action: actions.onSeparate)
                        SwiftUI.Menu("Move to Folder") {
                            Button("Pinned") { actions.onMoveToFolder(nil) }
                            ForEach(folders) { choice in
                                Button(String(repeating: "    ", count: choice.depth) + choice.title) { actions.onMoveToFolder(choice.id) }
                            }
                        }
                        Divider()
                        Button("Close Split", action: actions.onCloseSplit)
                    }
            }
        }
        .font(Theme.rowFont)
        .padding(3)
        .frame(height: Theme.tabRowHeight)
        .background {
            if isSelected {
                let pill = RoundedRectangle(cornerRadius: Theme.rowRadius).fill(palette.selection.color.opacity(0.55))
                if let selectionPill { pill.matchedGeometryEffect(id: "selection", in: selectionPill) } else { pill }
            } else if hovering {
                RoundedRectangle(cornerRadius: Theme.rowRadius).fill(palette.hover.color)
            }
        }
        .onHover { hovering = $0 }
        .help(models.map(\.displayTitle).joined(separator: " | "))
    }

    private struct Cell: View {
        @ObservedObject var model: TabViewModel
        let isFocused: Bool
        let showsFocus: Bool
        var body: some View {
            SplitCellLabel(icon: model.favicon, title: model.displayTitle, isFocused: isFocused, showsFocus: showsFocus)
        }
    }
}
```

`TabRowView` is `private` in `SidebarView.swift`. Make it `fileprivate`→internal (remove `private`) so `TabRowView.FolderChoice` can be used here. Check that `TabViewModel` exposes `favicon: NSImage?` (it is used in `ProfileSlide`: `state.models.compactMapValues(\.favicon)`) and `displayTitle`.

- [ ] **Step 2: Draw the row** (`SidebarView.swift`)

At the top of `row(_ record:depth:)`, before `if let model = state.model(record.id)`:

```swift
        if let split = state.list.split(containing: record.id) {
            let models = split.layout.tabIDs.compactMap { state.model($0) }
            SplitRow(
                split: split,
                models: models,
                isSelected: state.selectedID.map(split.layout.contains) ?? false,
                folders: folderChoices,
                actions: SplitRow.Actions(
                    onSelect: { state.select($0) },
                    onRemoveFromSplit: { state.removeFromSplit($0) },
                    onSeparate: { state.separateTabs(split.id) },
                    onCloseSplit: { state.closeSplit(split.id) },
                    onMoveToFolder: { state.moveTab(record.id, toFolder: $0) }
                ),
                selectionPill: reduceMotion ? nil : selectionPill
            )
            .padding(.leading, PinnedRow.indent(depth))
            .onDrag {
                TabDragTracker.shared.began(state: state)
                return NSItemProvider(object: SidebarDragItem.tab(record.id).payload as NSString)
            }
            .onDrop(of: [.text], delegate: TabDropDelegate(state: state, target: .before(record.id)))
            .transition(rowTransition)
        } else if let model = state.model(record.id) {
```

(`TabDragTracker` comes in Task 11. Until then, write the `.onDrag` without its first line.) Use `if … else if` so the existing body becomes the `else if`.

- `TabRowView`'s selection check `state.selectedID == record.id` is fine. A split's lead is never shown through `TabRowView`.
- The tab row menu's "Pin Tab" on a split lead isn't reachable, since the split row has no such item. Pinning a split is done by dragging the row into Pinned (the existing drop targets).

- [ ] **Step 3: The peek** (`SidebarPeek.swift`, `ProfileSlide.swift`)

- Add `var splitRows: [String: (split: SplitRecord, tabs: [TabRecord])] = [:]` to `SidebarPeek.Snapshot`, keyed by the lead id.
- In both places that build a snapshot in `ProfileSlide`, fill it:
  - for the live state: `Dictionary(uniqueKeysWithValues: state.list.splits.compactMap { split in state.list.slots.first { $0.splitID == split.id }.map { ($0.id, (split, state.list.tabs(inSplit: split.id))) } })`;
  - from the store: the same with `list`.
- Give `Snapshot`'s memberwise init a default (`= [:]`), or pass `splitRows: [:]` in the empty initializer around line 96.
- In `SidebarPeek.row(_:)`, at its top: if `snapshot.splitRows[record.id]` exists, return an `HStack` of `SplitCellLabel(icon: snapshot.favicons[tab.id], title: tab.displayTitle, isFocused: split.focusedTabID == tab.id, showsFocus: snapshot.selectedID.map(split.layout.contains) ?? false)` cells, styled like `SplitRow` (32 pt high, 3 pt padding, the selection pill when selected). `snapshot.favicons` must include members, so build it from `list.all` (it already does).

- [ ] **Step 4: Check by hand**

Run `make build && make run`, make a split, and check:
- The sidebar shows one row with two cells, and the focused cell has a pill.
- Clicking a cell focuses that pane.
- The cell menu's actions all work: Remove from Split, Separate Tabs, Close Split, Move to Folder.
- Dragging the row into Pinned and into a folder moves it as one, and it survives a relaunch.
- Swiping to another Profile and back draws the split row in the sliding copy.

- [ ] **Step 5: Commit**

```bash
git add App
git commit -m "feat(app): the split row in the sidebar and its peek"
```

---

### Task 11: Drag a tab onto the edge of a pane

**Files:**
- Modify: `App/Sources/SplitContentView.swift`, `App/Sources/SidebarView.swift`, `App/Sources/BrowserWindowController.swift`

CEF's page views are drag destinations themselves, so a drop on a page never reaches `SplitContentView`. While a sidebar tab is being dragged, a transparent overlay covers the content area and takes the drop.

- [ ] **Step 1: Track sidebar drags** (`SidebarView.swift`, near `SidebarDragItem`)

```swift
/// Knows when a sidebar tab is being dragged, so the content area can show its drop
/// overlay. SwiftUI says when a drag starts but not when it ends: the mouse button
/// coming up ends it.
final class TabDragTracker {
    static let shared = TabDragTracker()
    /// The window whose sidebar started the drag shows its overlay; nil ends it.
    var onChange: ((WindowState?) -> Void)?
    private var timer: Timer?

    func began(state: WindowState) {
        onChange?(state)
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 0.2, repeats: true) { [weak self] _ in
            if NSEvent.pressedMouseButtons & 1 == 0 { self?.ended() }
        }
    }

    func ended() {
        timer?.invalidate()
        timer = nil
        onChange?(nil)
    }
}
```

In `TabRowView`'s `.onDrag`, call `TabDragTracker.shared.began(state:)` first. `TabRowView` has no `state`: add an `onDragStart: () -> Void` closure to it and pass `{ TabDragTracker.shared.began(state: state) }` from `SidebarView.row`. Do the same for the split row (Task 10's `.onDrag`). Folder rows don't start it: folders can't go into a split.

- [ ] **Step 2: The overlay** (`SplitContentView.swift`)

```swift
/// Covers the content area during a sidebar tab drag: shows the band of the edge under
/// the pointer and drops the tab there.
final class DropOverlayView: NSView {
    /// The pane frames to aim at (the content view's, same coordinates).
    var frames: () -> SplitFrames = { SplitFrames(panes: [], dividers: []) }
    /// Whether that tab may go beside that pane.
    var canDrop: (_ tabID: String, _ paneID: String) -> Bool = { _, _ in false }
    var onDrop: ((_ tabID: String, _ paneID: String, _ edge: SplitEdge) -> Void)?

    private let band = NSView()
    override var isFlipped: Bool { true }

    override init(frame: NSRect) {
        super.init(frame: frame)
        registerForDraggedTypes([.string])
        band.wantsLayer = true
        band.layer?.backgroundColor = NSColor(srgbRed: 0, green: 0xC2 / 255.0, blue: 1, alpha: 0.25).cgColor
        band.layer?.cornerRadius = 8
        band.isHidden = true
        addSubview(band)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    private func target(_ info: NSDraggingInfo) -> (tabID: String, paneID: String, edge: SplitEdge, rect: CGRect)? {
        guard let payload = info.draggingPasteboard.string(forType: .string),
              case .tab(let tabID)? = SidebarDragItem(payload: payload) else { return nil }
        let point = convert(info.draggingLocation, from: nil)
        guard let pane = frames().panes.first(where: { $0.rect.contains(point) }),
              pane.tabID != SplitLayout.placeholderID,
              let edge = SplitFrames.dropEdge(at: point, in: pane.rect),
              canDrop(tabID, pane.tabID) else { return nil }
        var rect = pane.rect
        switch edge {
        case .left: rect.size.width /= 2
        case .right: rect.origin.x += rect.width / 2; rect.size.width /= 2
        case .top: rect.size.height /= 2
        case .bottom: rect.origin.y += rect.height / 2; rect.size.height /= 2
        }
        return (tabID, pane.tabID, edge, rect)
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation { draggingUpdated(sender) }

    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        guard let target = target(sender) else { band.isHidden = true; return [] }
        band.frame = target.rect
        band.isHidden = false
        return .move
    }

    override func draggingExited(_ sender: NSDraggingInfo?) { band.isHidden = true }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        band.isHidden = true
        guard let target = target(sender) else { return false }
        onDrop?(target.tabID, target.paneID, target.edge)
        TabDragTracker.shared.ended()
        return true
    }
}
```

Check `SidebarDragItem`'s initializer from a payload. Its existing decoding is in `TabDropDelegate.performDrop` (it reads the string and parses `folderPrefix`). Reuse that, adding an `init?(payload:)` if none exists.

- [ ] **Step 3: Show it from the window** (`BrowserWindowController.swift`)

- Add `private let dropOverlay = DropOverlayView()` above `splitContent` in `webContainer`, with the same frame and autoresizing, hidden.
- In `init`:

```swift
        dropOverlay.frames = { [weak self] in self?.splitContent.frames ?? SplitFrames(panes: [], dividers: []) }
        dropOverlay.canDrop = { [weak self] tabID, paneID in
            guard let self, let tab = self.state.list.tab(id: tabID), tab.section != .favorite,
                  tab.splitID == nil || tab.splitID != self.state.list.tab(id: paneID)?.splitID,
                  tabID != paneID else { return false }
            return (self.state.list.split(containing: paneID)?.layout.paneCount ?? 1) < SplitLayout.maxPanes
        }
        dropOverlay.onDrop = { [weak self] tabID, paneID, edge in self?.state.dropTab(tabID, beside: paneID, edge: edge) }
        TabDragTracker.shared.onChange = { [weak self] dragging in
            guard let self else { return }
            self.dropOverlay.isHidden = dragging !== self.state || self.state.selectedID == nil
        }
```

`TabDragTracker.shared.onChange` is a single closure, but several windows (⌘N) exist. Make `onChange` a list of observers keyed by `ObjectIdentifier(self)`: `private var observers: [ObjectIdentifier: (WindowState?) -> Void]`, with `observe(_ owner: AnyObject, _ block:)` and `remove(_ owner:)`. Call `remove(self)` in `windowWillClose`.

- [ ] **Step 4: Check by hand**

Run `make build && make run`, then:
1. Drag a Today tab over the page. A blue band shows on the left, right, top or bottom half of the pane, depending on the edge you're near. Drop it, and the split forms on that side.
2. Drag a third tab onto a pane's bottom edge: it nests.
3. With 4 panes, no band shows. A favorite shows no band.
4. Drop on the sidebar as before: rows still reorder, and the overlay disappears when the drag ends anywhere.
5. Pages still accept dropped links and files when no sidebar drag is under way.

- [ ] **Step 5: Commit**

```bash
git add App
git commit -m "feat(app): drop a sidebar tab on a pane's edge to split"
```

---

### Task 12: Smoke run `split-view`

**Files:**
- Modify: `Packages/UsunCore/Sources/UsunCore/SmokeConfig.swift`, `Packages/UsunCore/Tests/UsunCoreTests/SmokeConfigTests.swift`, `App/Sources/SmokeRunner.swift`, `scripts/smoke.sh`

- [ ] **Step 1: The scenarios** (`SmokeConfig.swift`, the `Scenario` enum)

```swift
        /// Load `url` (title "Usun Smoke OK"), split right (⌘D) and pick tab-two.html for
        /// the new pane; pass when both panes have loaded (tab-two's title is
        /// `expectedTitle`) as one split of two panes, tab-two focused. Saved on quit.
        case splitViewWrite = "split-view-write"
        /// Run on the data of a split-view-write run: the split comes back (row of smoke.html
        /// and tab-two.html, tab-two focused and loaded, its neighbour loaded too); ⌘W on the
        /// focused pane ends the split, leaving smoke.html a normal tab; pass then.
        case splitViewCheck = "split-view-check"
```

Add both names to the doc comment's list. In `SmokeConfigTests`, add an assertion that `"split-view-write"` parses to `.splitViewWrite`, next to the existing parse test (copy its pattern).

- [ ] **Step 2: The runner** (`SmokeRunner.swift`)

Add the state `private var startedSplit = false`, then add these cases to `check()`'s `switch`:

```swift
        case .splitViewWrite:
            checkSplitWriteStep(title: title)
        case .splitViewCheck:
            checkSplitCheckStep(selected, title: title)
```

and:

```swift
    /// split-view-write: ⌘D on the first page, pick tab-two.html, wait for both panes.
    private func checkSplitWriteStep(title: String) {
        if !startedSplit, title == Self.firstPageTitle {
            startedSplit = true
            state.beginSplit(.right)
            guard state.pendingPane != nil else { return fail("⌘D made no empty pane") }
            state.fillPendingPane(withURL: secondPageURL)
            return
        }
        guard startedSplit, title == config.expectedTitle else { return }
        guard let split = state.shownLayout, split.paneCount == 2,
              case .split(.row, _, _) = split else { return fail("expected a row of 2 panes, got \(String(describing: state.shownLayout))") }
        guard let first = state.list.all.first(where: { $0.url.hasSuffix("smoke.html") }),
              state.model(first.id)?.tab?.title == Self.firstPageTitle else { return }  // wait for the left pane
        flushThenFinish()
    }

    /// split-view-check: the split is restored with its focus; ⌘W ends it.
    private func checkSplitCheckStep(_ selected: TabViewModel, title: String) {
        guard title == config.expectedTitle else { return }
        if !startedSplit {
            startedSplit = true
            guard let split = state.list.split(containing: selected.id) else { return fail("the split was not restored") }
            guard split.layout.paneCount == 2, split.focusedTabID == selected.id else {
                return fail("restored split: \(split.layout.tabIDs), focus \(split.focusedTabID ?? "none")")
            }
            guard let other = split.layout.tabIDs.first(where: { $0 != selected.id }),
                  state.model(other)?.isLoaded == true else { return fail("the other pane was not loaded") }
            state.closeTab(selected.id)
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in
                guard let self else { return }
                if !self.state.list.splits.isEmpty { return self.fail("⌘W did not end the split") }
                if self.state.list.all.count != 1 { return self.fail("expected one tab left, got \(self.state.list.all.count)") }
                self.finish(ok: true)
            }
        }
    }
```

`secondPageURL`, `flushThenFinish()`, `fail` and `finish` already exist (session-write and profiles-write use them). Adapt the names if they differ. Also check that the end-of-run checks around line 851–865 don't reject the new scenarios, and add `.splitViewWrite` and `.splitViewCheck` where scenarios are listed. `check()` reads `state.selected`, which for these scenarios is the focused pane.

- [ ] **Step 3: The script** (`scripts/smoke.sh`)

Add `split-view` to the `SMOKE_ONLY` list in the header comment, with a description:

```
#   split-view  ⌘D splits the page and the command bar's pick (tab-two.html) loads in the new
#             pane; quit and relaunch: the split comes back (layout, focus, both panes loaded);
#             ⌘W on the focused pane ends it
```

and after the session block:

```bash
if want split-view; then
  run_app split-view-write smoke.html split-view-write "Usun Tab Two" "$WORK/split" tab-two.html
  run_app split-view-check smoke.html split-view-check "Usun Tab Two" "$WORK/split" tab-two.html
fi
```

`run_app`'s last argument is the expected URL page of the result JSON. If the check run's result compares the *selected* tab's URL, the write run ends on tab-two.html. The check run ends after ⌘W with smoke.html selected, so pass `smoke.html` as the check run's sixth argument if the comparison fails.

- [ ] **Step 4: Run it**

Run: `make test && SMOKE_ONLY=split-view make smoke`
Expected: both runs pass. Then run `make smoke`: every scenario passes, including `devtools-dock`, whose ⇧⌘D step calls `toggleDock` directly and doesn't depend on the shortcut.

- [ ] **Step 5: Commit**

```bash
git add Packages App scripts
git commit -m "test: split-view smoke run (make, restore, close)"
```

---

### Task 13: Docs and wrap-up

**Files:**
- Modify: `CHANGELOG.md`, `README.md` (shortcut table, if it has one), `docs/superpowers/specs/2026-11-24-usun-browser-design.md` (§6.6 table)

- [ ] **Step 1: CHANGELOG** (under `## Unreleased`, above Plan 2C)

```markdown
### Plan 4: split view (2026-12-15)

**New**
- Split view: two to four tabs of a Profile side by side or stacked. ⌘D splits right and
  ⇧⌘D splits down; the new pane opens the command bar (pick a tab of this Profile and it
  moves there, or anything else opens there; Esc removes the empty pane). Each split
  divides the focused pane, so rows and columns nest.
- Drag a tab from the sidebar onto the left, right, top or bottom of a pane to split there.
- The focused pane has a thin Astral Blue ring; click a pane or use ⌥⌘← / ⌥⌘→. The
  address, ⌘L, reload, back and forward, zoom and DevTools act on it. Each pane has its own
  docked DevTools and crash panel.
- Drag the gaps between panes to resize (at least 15%); double-click one to make its sides equal.
- In the sidebar a split is one row with a cell per pane; it moves, pins and goes into
  folders as one. Its menu: Remove from Split, Copy Link, Separate Tabs, Move to Folder,
  Close Split. ⌘W closes the focused pane; a split of one tab ends. A Today split is
  archived when all its tabs have been idle for 12 hours.
- Splits are saved (schema v5: a `splits` table and `tabs.split_id`) and restored at launch;
  a damaged split is repaired from its tabs.

**Changed**
- Developer › Toggle Dock is now ⌥⇧⌘D (⇧⌘D is Split Down).

**Tests**
- Unit tests for `SplitLayout`, `SplitFrames`, splits in `TabList`, archiving and schema v5.
  New smoke run `split-view`: split, relaunch, close.
```

- [ ] **Step 2: Shortcuts**

In the design spec's §6.6 table, add Split right / down (⌘D / ⇧⌘D) and Focus pane (⌥⌘← / ⌥⌘→). Do the same in the README if it lists shortcuts (`grep -n "⌘" README.md`).

- [ ] **Step 3: Full verification**

Run: `make test && make smoke`
Expected: all unit tests pass and every smoke scenario passes. Then go through the spec's manual checklist (§6) once: drag to an edge, resizing, ⌥⌘←/→, a split in a folder, archiving a Today split (set the clock, or use Clear on the Today divider), DevTools docked in one pane, a crash in one pane (`chrome://crash`), and a Profile switch with splits on both sides.

- [ ] **Step 4: Commit**

```bash
git add CHANGELOG.md README.md docs
git commit -m "docs: split view in the changelog and shortcut tables"
```

---

## Self-review notes (done while writing)

- **Spec coverage:**

  | Spec section | Task |
  |---|---|
  | §3.1 | 1 |
  | §3.2 | 3 |
  | §3.3 | 4 (consistency asserts) |
  | §3.4 | 3 and 4 |
  | §3.5 and §3.6 | 4 (refined, see the top) |
  | §3.7 | 5 |
  | §4.1 | 7, 9 and 11 |
  | §4.2 | 7, 8 and 9 |
  | §4.3 | 4, 7 and 10 |
  | §4.4 | 10 |
  | §4.5 | 9 and 13 |
  | §5 | 6–11 |
  | §6 | 1–5, 12 and 13 |

- **Known limits, accepted:**
  - Picking an archived tab for a pane opens its address and leaves it in the archive (⌘T takes it out; the pane pick doesn't).
  - "Close Split" closes the tabs one at a time, through each page's leave-site prompt.
- **Names used across tasks:** `insert(_:beside:edge:)`, `removeFromSplit`, `dissolveSplit(id:)`, `setSplitLayout(id:_:)`, `setSplitFocus(id:tabID:)`, `split(containing:)`, `tabs(inSplit:)`, `slots`, `SplitLayout.placeholderID`, `WindowState.shownLayout`, `pendingPane`, `beginSplit`, `fillPendingPane(withTab:)`, `fillPendingPane(withURL:)`, `dropTab`, `focusPane(offset:)`, `separateTabs`, `closeSplit`, `resizeSplit`.
