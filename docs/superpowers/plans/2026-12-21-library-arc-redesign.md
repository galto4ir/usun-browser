# Library Arc-style Redesign Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** The Library looks like Arc's (section column on the left, list on the right), widens the sidebar to 420 pt while open, and gains a 💡 Suggest page that embeds `https://usun.galto4ir.dev/contact`.

**Architecture:** The width rule lives in UsunCore (`SidebarWidth.library`) and is stored next to the sidebar width in `SidebarWidthSetting`. `BrowserWindowController` uses the Library width while `library.isOpen` and animates the change. `LibraryPanel` is rebuilt as a rail plus content. The Suggest page is a `UBTab` owned by `LibraryModel`, created on demand and closed with the Library. UBTab gains `mainFrameStatus` from CEF's load handler, so an HTTP error or a network error shows a fallback message.

**Tech Stack:** Swift 6 / SwiftUI / AppKit, CEF 158 (Objective-C++), XCTest in `Packages/UsunCore`.

Spec: `docs/superpowers/specs/2026-12-21-library-arc-redesign-design.md`.

---

### Task 1: Library width rule (UsunCore)

**Files:**
- Modify: `Packages/UsunCore/Sources/UsunCore/SidebarWidth.swift`
- Modify: `Packages/UsunCore/Sources/UsunCore/Models.swift` (SettingKey)
- Test: `Packages/UsunCore/Tests/UsunCoreTests/SidebarWidthTests.swift`

- [ ] **Step 1: Failing tests**

```swift
    func testLibraryIsAtLeastTheSidebarAndItsSavedWidth() {
        XCTAssertEqual(SidebarWidth.library(sidebar: 280, saved: 420), 420)
        XCTAssertEqual(SidebarWidth.library(sidebar: 470, saved: 420), 470, "never narrower than the sidebar")
        XCTAssertEqual(SidebarWidth.parseLibrary(nil), SidebarWidth.libraryStandard)
        XCTAssertEqual(SidebarWidth.parseLibrary("100"), SidebarWidth.libraryMinimum)
        XCTAssertEqual(SidebarWidth.parseLibrary("900"), SidebarWidth.libraryMaximum)
        XCTAssertEqual(SidebarWidth.clampLibrary(500.4), 500)
    }
```

- [ ] **Step 2:** `cd Packages/UsunCore && swift test --filter SidebarWidthTests`. Expected: compile failure (no `library`).
- [ ] **Step 3: Implement** in `SidebarWidth`:

```swift
    /// The Library's width (it widens the sidebar while open, as Arc's Library is wide).
    public static let libraryStandard: Double = 420
    public static let libraryMinimum: Double = 320
    public static let libraryMaximum: Double = 640

    public static func clampLibrary(_ width: Double) -> Double {
        min(libraryMaximum, max(libraryMinimum, width.rounded()))
    }

    public static func parseLibrary(_ saved: String?) -> Double {
        guard let saved, let value = Double(saved), value.isFinite else { return libraryStandard }
        return clampLibrary(value)
    }

    /// The sidebar's width while the Library is open: never narrower than the sidebar.
    public static func library(sidebar: Double, saved: Double) -> Double {
        max(sidebar, clampLibrary(saved))
    }
```

  SettingKey: `public static let libraryWidth = "library.width"`.
- [ ] **Step 4:** Run the tests. Expected: PASS.
- [ ] **Step 5:** Commit: `feat(core): Library width rule`.

### Task 2: UBTab reports the main frame's load result

**Files:** `App/Sources/Engine/UBTab.h`, `UBTab+Internal.h`, `UBTab.mm`, `UBTabClient.h`, `UBTabClient.mm`

- [ ] **Step 1:** In `UBTab.h`:

```objc
/// The main frame's last load: its HTTP status (200, 404…), a negative Chromium net
/// error (-105 name not resolved…) when it failed, or 0 while loading or before any load.
@property(nonatomic, readonly) NSInteger mainFrameStatus;
```

  In `UBTab+Internal.h`: `@property(nonatomic, readwrite) NSInteger mainFrameStatus;`
- [ ] **Step 2:** In `UBTabClient.h`, under CefLoadHandler:

```cpp
  void OnLoadStart(CefRefPtr<CefBrowser> browser, CefRefPtr<CefFrame> frame,
                   TransitionType transition_type) override;
  void OnLoadEnd(CefRefPtr<CefBrowser> browser, CefRefPtr<CefFrame> frame,
                 int httpStatusCode) override;
  void OnLoadError(CefRefPtr<CefBrowser> browser, CefRefPtr<CefFrame> frame,
                   ErrorCode errorCode, const CefString& errorText,
                   const CefString& failedUrl) override;
```

  In `UBTabClient.mm`:

```cpp
void UBTabClient::OnLoadStart(CefRefPtr<CefBrowser> browser, CefRefPtr<CefFrame> frame,
                              TransitionType) {
  if (!IsOwnBrowser(browser) || !frame->IsMain()) return;
  tab_.mainFrameStatus = 0;
}

void UBTabClient::OnLoadEnd(CefRefPtr<CefBrowser> browser, CefRefPtr<CefFrame> frame,
                            int httpStatusCode) {
  if (!IsOwnBrowser(browser) || !frame->IsMain()) return;
  // A failed load also ends here (status 0): keep the error OnLoadError set.
  if (httpStatusCode > 0) tab_.mainFrameStatus = httpStatusCode;
  [tab_ stateChanged];
}

void UBTabClient::OnLoadError(CefRefPtr<CefBrowser> browser, CefRefPtr<CefFrame> frame,
                              ErrorCode errorCode, const CefString&, const CefString&) {
  // ERR_ABORTED: the user or a new navigation stopped it, not a failure.
  if (!IsOwnBrowser(browser) || !frame->IsMain() || errorCode == ERR_ABORTED) return;
  tab_.mainFrameStatus = errorCode;
  [tab_ stateChanged];
}
```

- [ ] **Step 3:** `make build`. Expected: builds.
- [ ] **Step 4:** Commit: `feat(engine): UBTab mainFrameStatus`.

### Task 3: Library width in the window

**Files:** `App/Sources/SidebarWidthSetting.swift`, `App/Sources/BrowserWindowController.swift`

- [ ] **Step 1:** In `SidebarWidthSetting`, add `@Published private(set) var libraryWidth = CGFloat(SidebarWidth.libraryStandard)`. Load it in `load(from:)` with `SidebarWidth.parseLibrary`. Add `previewLibrary(_:)`, `saveLibrary()` and `resetLibrary()`, which mirror the sidebar ones and use `SettingKey.libraryWidth` and `clampLibrary`.
- [ ] **Step 2:** In `BrowserWindowController`:
  - `shownSidebarWidth` returns `CGFloat(SidebarWidth.library(sidebar: Double(setting.width), saved: Double(setting.libraryWidth)))` while `library.isOpen`, and `setting.width` otherwise.
  - The resize handle's onDrag/onEnd/onReset call the library variants while `library.isOpen`. `widthAtDragStart` starts from `shownSidebarWidth`.
  - `widthSink` merges `$width`, `$libraryWidth` and `library.$isOpen`. On a change it calls `applySidebarWidth(shownSidebarWidth, animated:)`, animated (0.28 s ease-out, `NSAnimationContext` with `allowsImplicitAnimation` on `root.layoutSubtreeIfNeeded()`) only when `isOpen` changed.
- [ ] **Step 3:** `make build`. Open the Library; the sidebar widens to 420 pt and goes back on ←.
- [ ] **Step 4:** Commit.

### Task 4: Suggest page model

**Files:** Create `App/Sources/SuggestPage.swift`; modify `App/Sources/LibraryPanel.swift` (LibraryModel)

- [ ] **Step 1:** `LibraryModel.Part` gains `suggest = "Suggest"`. Add `static let suggestURL = "https://usun.galto4ir.dev/contact"`, `let suggest = SuggestPage()`, a `profile: UBProfileContext?` and an `onOpenTab: ((URL) -> Void)?` that the controller sets. `close()` calls `suggest.close()`.
- [ ] **Step 2:** `SuggestPage` (`@MainActor final class: NSObject, ObservableObject, UBTabDelegate`):
  - `@Published` state: `loading`, `failed`.
  - `tab: UBTab?`.
  - `load(profile:)` creates the tab once.
  - `retry()` calls `tab.reload()`.
  - `close()` calls `tab.close()` and sets the tab to nil.
  - `tabDidChangeState` sets `loading = tab.isLoading` and `failed = tab.mainFrameStatus < 0 || tab.mainFrameStatus >= 400`.
  - `tab(_:wantsNewTabWithURL:background:)` calls `onOpenTab`.
  - `tabDidClose` sets the tab to nil.
  - The other delegate methods do nothing.
  - `SuggestWebView` (NSViewRepresentable) hosts `tab.view` in a container NSView and fills it.
- [ ] **Step 3:** Build and commit.

### Task 5: Arc layout for the panel

**File:** `App/Sources/LibraryPanel.swift`

- [ ] **Step 1:** Replace the `LibraryPanel` body with an `HStack(spacing: 0)` of `rail` (width 96) and `content`. The rail holds `RailTile` for Media and Downloads (symbol 20 pt, label 11 pt semibold, 12 pt radius, selected fill `palette.selection`, hover fill `palette.hover` and scale 1.03 spring), then a Spacer, then a bottom row: `HoverIconButton("arrow.left")` closes, and `SuggestButton` is a lightbulb with an Astral Blue glow that pops up on hover.
- [ ] **Step 2:** Content:
  - Downloads and Media: a search row with the placeholder "Search Downloads…" or "Search Media…" and a Filter button labelled "Filter", or the kind's title when not All. Media's filter offers All, Images and Videos.
  - The lists stay as now. The Media grid uses `GridItem(.flexible())` ×3, and the tile hover shows the name on a gradient.
  - Suggest: the title "Suggest a feature" and the `SuggestWebView`, a thin loading line while `loading`, and the fallback message with Try Again when `failed`.
- [ ] **Step 3:** Progress bar: add a glow (`shadow(color: astralBlue.opacity(0.7), radius: 3)`).
- [ ] **Step 4:** Build and snapshot (`USUN_SNAPSHOT_REVEAL=library|media|suggest`).
- [ ] **Step 5:** Commit.

### Task 6: Wiring, snapshot hook, changelog

- [ ] In `BrowserWindowController`, set `library.profile = state.profile` (on each profile switch too) and `library.onOpenTab = { [weak self] in self?.state.newTab(url: $0) }`.
- [ ] Add the `suggest` value to `WindowSnapshot`.
- [ ] Run unit tests, smoke `download` and `page`, and take the snapshots.
- [ ] Add a CHANGELOG entry. Merge `--no-ff`.
