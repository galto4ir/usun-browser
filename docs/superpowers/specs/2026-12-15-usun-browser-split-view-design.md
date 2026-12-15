# Usun Browser — Split View (Plan 4) Design

Agreed with the user on 2026-12-15. It refines §6.5 of `2026-11-24-usun-browser-design.md`.

## 1. What it is

Two to four tabs of one Profile, shown together in the content area and saved across relaunches. Each split you make divides the focused pane, so the panes form a nested tree, as in Usun Terminal. In the sidebar the split is one Arc-style row.

## 2. Decisions

| Question | Decision |
|---|---|
| Layout | A nested tree of rows and columns, at most 4 panes. |
| Saved? | Yes: schema v5, restored at launch. |
| ⇧⌘D clash | Developer › Toggle Dock moves to **⌥⇧⌘D**. ⌘D is Split Right, ⇧⌘D is Split Down. |
| Sidebar | One 32 pt row with a cell per pane (icon and short title). |
| Storage | A `splits` table; tabs stay real tabs with a `split_id`. |
| Favorites | A favorite can't be in a split in this version: Split Right/Down are greyed out on a favorite. Picking a favorite for a pane opens its address in a new tab and the favorite stays in the grid. |

## 3. Data (UsunCore)

> **Refinement (2026-12-15).** Planning (see the plan's "Spec refinement") changed where splits live in the code and how they are saved, not how they behave. A split is **one sidebar row led by its lead tab**, which sits in Pinned, Today or a folder like any tab; the split's other tabs are **members** that share the lead's section, folder and position. There is no `.split` list item or tree node, and no per-operation store calls: `TabList` does the split operations, and the app saves the whole snapshot (tabs, folders and splits) as before. Damaged splits are repaired in memory at load and written by the next save. §3.3–3.6 below describe what was built.

### 3.1 `SplitLayout`

A pure value tree:

```swift
public indirect enum SplitLayout: Equatable, Sendable {
    case pane(String)                                // a tab id
    case split(SplitAxis, [SplitLayout], [Double])   // axis, children, fractions
}
public enum SplitAxis: String, Sendable, Codable { case row, column } // row = side by side
public enum SplitEdge: Sendable, Equatable { case left, right, top, bottom }
```

Rules (all unit-tested):
- `inserting(_:beside:edge:)` puts the new tab on the left, right, top or bottom edge of a pane (`SplitEdge.axis` is `row` for left/right and `column` for top/bottom; left and top go first). If the pane's parent already has that axis, the new tab joins it as a sibling, and the pane's share is halved between the two. Otherwise the pane becomes a nested split of two halves. Nil for an unknown pane or a tab already in the layout.
- `maxPanes = 4`. Inserting into a 4-pane layout returns nil.
- `removing(_:)`: the removed pane's share goes to its neighbours in proportion. A split left with one child is replaced by that child, and a child split of the same axis as its parent is merged into it. Removing the last pane returns nil.
- `movingDivider(at:index:by:)` moves the divider between two children of the split at a path, keeping each at least 15% (`minFraction`) and the sum 1. A non-finite delta or a wrong path changes nothing.
- `equalizing(at:)` gives every child of that split the same share.
- `tabIDs` lists the tabs in reading order (depth first: left to right, top to bottom).
- `neighbor(of:offset:)` gives the previous (-1) or next (+1) tab in reading order, or nil at either end (no wrapping).
- `repaired(keeping:)` removes panes whose tab is not in the list and appends missing tabs on the right, up to `maxPanes`; with no pane kept it is a row of the first tabs. It may return a single pane or leave tabs out, which the caller must then clear.
- `contains(_:)`, `paneCount`, `child(at:)` and `row(_:)` are also provided.
- JSON through `json` and `init?(json:)`. Decoding validates the tree: at most 4 panes, no empty or placeholder id, no empty splits, `fractions.count == children.count`, fractions positive, no tab twice. Anything else gives nil. A split inside a split of the same axis is merged.

### 3.2 Schema v5

- A new table `splits(id TEXT PRIMARY KEY, profile_id TEXT NOT NULL REFERENCES profiles(id) ON DELETE CASCADE, layout TEXT NOT NULL, focused_tab_id TEXT)`.
- `tabs` gains `split_id TEXT REFERENCES splits(id) ON DELETE SET NULL`. This uses `ALTER TABLE ADD COLUMN`, so the table isn't rebuilt.
- The migration follows `BrowserStore.migrate`'s rules: it runs in a transaction, and the foreign-key check runs before the commit. A failure undoes the migration and leaves the file as it was.
- `SplitRecord { id, profileID, layout, focusedTabID }`; `TabRecord.splitID: String?`.

### 3.3 Invariants

- Every tab of a split has the same `profileID`, `section`, `folderID` and `position`: those of the split's lead, the tab that is its row (in Pinned, a folder or Today). The other tabs (members) take the lead's values whenever the list changes. Their order is the layout's reading order, which the layout JSON keeps; the snapshot also writes a split's tabs in reading order, so on load the first in reading order leads.
- A split has 2–4 tabs. A split that would drop below 2 ends, and its last tab's `splitID` is cleared.
- A tab in `favorite` or `archived` never has a `splitID`.
- `BrowserStore.splitProblem` checks a snapshot before it is saved: split ids unique, every split the Profile's with at least 2 of the saved tabs in it, and every tab's split one of the saved splits, never on a favorite. A snapshot that breaks these is a bug (precondition failure).

### 3.4 Loading and repair

When a Profile's tabs are loaded:
- `BrowserStore.splits(profileID:)`: if a split's layout can't be decoded, it becomes one `row` of the open tabs that point at the split, in position order, then the order they were saved (reading order: the snapshot writes a split's tabs that way), at most 4 (logged).
- `TabList.init` repairs the rest in memory: a tab pointing at a split that isn't there, or a favorite, loses its `splitID`. The layout keeps only tabs that point at the split (`SplitLayout.repaired(keeping:)`), and tabs pointing at the split but missing from the layout are added; any left out lose their `splitID`. A split left with fewer than 2 tabs ends. A focus on a tab not in the layout moves to the first pane. The first tab (Pinned before Today, then by position, then saved order) leads; the members take its section, folder and position.
- Nothing is written at load: the repaired list is written by the next save of the snapshot.

### 3.5 `TabList`

- `TabListItem` and `PinnedNode` are unchanged: a split is its lead's `.tab` item. `TabList.splits` holds the `SplitRecord`s; `slots` lists the rows (a split is its lead) and `all` every tab, a split's in reading order at its row.
- `split(id:)`, `split(containing:)`, `tabs(inSplit:)` and `rowID(of:)` (a member's row is its lead's) are provided.
- ⌘1–9 and `neighbor` treat a split as one row and give its focused tab. `selectionAfterRemoving` gives, for a tab in a split, the next pane (else the previous). Moves given a member's id move its split's row, with all its tabs.

### 3.6 Split operations (`TabList`) and saving

The operations are `TabList` methods; the store has none.

| Operation | What it does |
|---|---|
| `insert(_:beside:edge:)` | Puts a tab beside a pane on an edge. A pane on its own becomes a 2-pane split; the tab leaves its row (or its old split) and gets the focus. False, changing nothing, for favorites, unknown ids, a tab already in that split or a full split. |
| `removeFromSplit(_:)` | The tab gets a row of its own right after the split's (a lead hands the row to the next tab). A split left with one tab ends. |
| `dissolveSplit(id:)` | All its tabs become rows of their own, in reading order, where the split's row was. |
| `setSplitLayout(id:_:)` | Divider positions: the same tabs in new places or shares (anything else is ignored). |
| `setSplitFocus(id:tabID:)` | The focused pane. |
| `remove(id:)` (closing or archiving a tab) | Takes it out of its split first. |

Every operation keeps the invariants in 3.3. The app saves as for any tab change: the whole snapshot, `BrowserStore.replaceOpenTabs(profileID:with:folders:splits:)` (and `archive(_:keepingOpen:folders:splits:profileID:)` when archiving), in one transaction, 1 s after the last change.

### 3.7 Archiving

A Today split is archived when the latest `lastActive` among its tabs is more than 12 hours ago. The split is dissolved, and each tab is then archived as now.

## 4. Behaviour (app)

### 4.1 Making a split
- **⌘D / ⇧⌘D** (View › Split Right / Split Down, and the command bar's "Split right" and "Split down" commands) split the focused pane, or the selected tab if it isn't in a split yet.
- The new pane starts as an **empty placeholder** (not yet a tab), and the command bar opens in a "pick for pane" mode:
  - a tab of this Profile moves into the pane, leaving its old place or split;
  - anything else (an address, a search, history, a bookmark, a favorite, another Profile's tab or an archived tab) opens a new tab with that address in the pane. A favorite stays a favorite.
  - **Esc**, or closing the bar, removes the placeholder. A split that was only being created is not made.
- Greyed out when the focused tab is a favorite, when the split has 4 panes, or when no tab is shown.
- **Drag to the edge:** dragging a tab of this Profile from the sidebar over the content area shows, when the pointer is within the outer quarter of the pane under it, a highlighted band over the half of that pane on the nearest side (left, right, top or bottom). A split's row drags only within the sidebar; it never offers these bands. Dropping puts the tab on that side, as a sibling if the axis matches and nested otherwise.
  - Not offered when the split already has 4 panes, for favorites, or for the tab being dragged onto its own pane.
  - Dropping onto a single, unsplit tab makes a split.

### 4.2 Inside a split
- A click in a pane focuses it (`TabList.setSplitFocus`, saved with the next save). ⌥⌘← / ⌥⌘→ move focus in reading order.
- `WindowState.selected` is the focused tab. The address pill, ⌘L, ⌘R, back and forward, zoom, find, View Source, bookmarks and DevTools all act on it.
- With 2 or more panes, the focused pane gets a 1.5 pt Astral Blue (`#00C2FF`) ring inside its rounded card. Each pane is its own rounded card, with `Theme.contentInset` between cards.
- Dividers are the gaps between cards. Dragging one resizes its two sides (15% minimum, saved with the normal 1 s save delay after the drag ends), and double-clicking one equalizes that split. The pointer is the resize cursor over a divider.
- Each pane has its own docked DevTools and its own crash panel.
- Picking a tab that is in a split (in the sidebar or the command bar) shows the split and focuses that tab.

### 4.3 Ending a split
- ⌘W closes the focused pane's tab (`removeFromSplit`, then the normal close). The other panes fill the space. ⇧⌘T reopens the tab as a normal tab.
- A split left with one tab ends, and that tab is shown as a normal tab.
- "Separate Tabs" (in the split row's menu and the command bar) dissolves the split. The tabs stay next to each other, and the focused one stays selected.
- "Remove from Split" in a pane cell's menu moves that tab out, right after the split.

### 4.4 Sidebar
- The split row is 32 pt high, with up to 4 equal cells. Each cell has a 16 pt site icon and a truncated title, in reading order.
- When the split is selected, the row has the selection pill, and the focused cell has the selection fill, as an inner pill.
- Clicking a cell selects the split and focuses that pane.
- The row can be dragged like a tab: within Pinned and Today, and into folders.
- Menus:
  - the row's menu: Separate Tabs, Close Split (closes every tab, which ⇧⌘T reopens one at a time) and Move to Folder ▸;
  - a cell's menu: Remove from Split and Copy Link.
- The sliding copy of a neighbouring Profile's sidebar draws split rows the same way.

### 4.5 Shortcut changes
| Action | Keys |
|---|---|
| Split Right | ⌘D |
| Split Down | ⇧⌘D |
| Focus previous / next pane | ⌥⌘← / ⌥⌘→ |
| DevTools Toggle Dock | ⌥⇧⌘D (was ⇧⌘D) |

## 5. App structure

- `SplitContentView` replaces the window's single `TabContentView`. Given a `SplitLayout`, the tabs' views and the focused id, it lays out one `TabContentView` per pane (each with its DevTools and crash panel) and the dividers, and handles divider drags and drop bands. Frames are computed by a small pure function (`SplitFrames.compute(layout:bounds:gap:)`), which is unit-tested in UsunCore.
- `WindowState` gains split operations that update the `TabList` and save the snapshot, along with the placeholder pane (`pendingPane`).
- `BrowserWindowController.show` lays out the split containing the selected tab, or a single pane. Its menu items and validation are extended.
- `SidebarView` gets a `SplitRow`.
- The command bar gets the "pick for pane" mode and the commands Split right, Split down and Separate Tabs.

## 6. Testing
- **Unit tests (UsunCore):**
  - `SplitLayout`: split, joining a sibling versus nesting, the 4-pane limit, remove and collapse, fractions clamping and equalize, reading order, neighbours, and JSON round trip and validation;
  - `SplitFrames`;
  - `TabList` split rows (leads and members), shortcuts, neighbours and moves;
  - the `TabList` split operations (`insert`, `removeFromSplit`, `dissolveSplit`, `setSplitLayout`, `setSplitFocus`) and the invariants;
  - saving and reading the snapshot with splits, and `BrowserStore.splitProblem`;
  - repair: an unreadable layout in the store, and `TabList.init`'s repair of damaged splits;
  - archiving;
  - the v4→v5 migration on a v4 file with data in every table.
- **Smoke run `split-view`:** open a page, ⌘D, pick an address, and both panes load. Relaunch, and the split comes back with its layout and focus. Then ⌘W, and the split ends with one normal tab left.
- **Manual checklist:**
  - drag to an edge;
  - resizing dividers;
  - ⌥⌘←/→;
  - a split in a folder;
  - archiving a Today split;
  - DevTools docked in one pane;
  - a crash in one pane;
  - a Profile switch with splits on both sides.

## 7. Out of scope
- Splits that mix Profiles.
- Favorites in splits.
- Dragging a pane in the content area to reorder panes. Reorder by "Remove from Split" and dropping the tab back.
- More than 4 panes.
- Memory use per tab and the sidebar meter. They are the next small plan.
