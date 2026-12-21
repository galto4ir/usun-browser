# First-launch welcome and import — design (2026-12-21)

A new user installs Usun Browser from the `.dmg`, opens it, and is welcomed by a designed
card that brings their old browser over. Before this there was no first-launch screen: the
app opened on an empty window, and import was only File › Import from Another Browser…, a
plain 460 × 480 sheet of checkboxes.

Mockups: `.superpowers/brainstorm/76983-1797827942/content/flow.html` (not committed).

## Decisions (user, 2026-12-21)
- **Scope A:** Welcome → Bring your stuff over → Importing → All set. No default-browser,
  theme or tour steps.
- **Placement C:** a card over the browser window, which shows dimmed behind it.
- **Choose step A:** one tile per browser found; everything comes by default; per-Space and
  per-profile choices are behind "Customize".
- The four-step flow as mocked up, approved as is.

## The flow
The card is 440 pt wide, on the installer's look: Deep Space with a faint starfield, a
planet horizon with a cyan → violet rim glow along the bottom, Sora headings, SF Pro text,
the signature-gradient primary button. Steps slide sideways; the card background stays still.

1. **Welcome.** The app icon with a soft cyan/violet glow, "Welcome to Usun Browser",
   "A calm, private browser with your Profiles in a sidebar. No accounts. No telemetry.
   Ads blocked.", the primary button **Get started**, and three step dots (Welcome, Bring
   your stuff over, All set; Importing shares the second). When no other
   browser is found, the button is **Start browsing** and finishes the flow.
2. **Bring your stuff over.** "Found on this Mac. Nothing leaves it."
   - One tile per browser found (Arc, Chrome, Brave, Edge, in that order), with the
     browser's real app icon (`NSWorkspace` icon of its bundle) and what it holds:
     "3 Spaces" (Arc), "2 profiles" (the others). All tiles start chosen; a chosen tile
     glows Astral Blue with a ✓ badge; clicking toggles it.
   - Four chips, all on: **Tabs & Spaces** (only when Arc is found), **Bookmarks**,
     **History**, **Logins**. Clicking toggles one.
   - **Customize ›** swaps the tiles for a list grouped by browser, one switch per Arc
     Space (its emoji or icon, tab count) and per browser profile; **‹ Back** returns.
     Turning off every item of a browser un-chooses its tile, and choosing a tile turns all
     its items on.
   - Footer: **Start fresh** (finishes the flow, imports nothing) and the primary button
     **Import N Profiles** (N = items chosen, "Import 1 Profile"), disabled when N is 0 or
     no chip is on.
   - When a chosen browser is running, Import shows a red line "Quit Arc, then try again."
     and the button reads **Retry** (today's rule).
3. **Importing.** "Bringing it over…", one row per chosen item, in order: its icon, its
   name, a status line, a thin gradient progress bar, and on the right a spinner while it
   runs, ✓ when done, or nothing while waiting (row dimmed).
   - Status lines: "Waiting", "Reading bookmarks…", "Reading history…", "Reading logins…",
     "Saving…", "Bringing logins…", then the counts ("18 tabs · 412 bookmarks · 3,210
     history · logins"), or a problem in red.
   - When Logins is on, a note: "🔑 macOS asks once per browser for its “Safe Storage”
     key. Click **Always Allow** to bring your logins."
   - **Stop** (bottom right): the import ends after its current step; what came over stays.
4. **All set.** "You're all set", "N Profiles are in your sidebar. Swipe between them.",
   the imported Profiles' icons in a row (glowing tiles), the totals ("41 tabs · 1,028
   bookmarks · 9,400 history entries"), then in muted text: saved passwords found and not
   imported (with "use your password manager's own import"), "Stopped: the rest was not
   imported." when stopped, and any problems in red. **Start browsing** closes the card and
   shows the first imported Profile.

**File › Import from Another Browser…** opens the same card at step 2 (no Welcome, no
step dots); its footer has **Cancel** instead of Start fresh, and when nothing is found it
says "No Arc, Chrome, Brave or Edge data was found on this Mac." with **Close**. The old
`ImportSheet` is removed.

## When the welcome shows
- `BrowserStore` setting `welcome.pending`. It is written `"1"` when the app creates its
  database (`app.sqlite` did not exist at launch); finishing the flow (Start browsing,
  Start fresh, or All set's Start browsing) deletes it.
- At launch, after the main window opens: if the setting is present, the card opens at
  step 1. A quit during the flow (even mid-import) leaves it set, so the welcome shows
  again next launch; an import that was stopped by quitting keeps what it saved.
- Existing installs never get the setting, so they never see it.
- Smoke runs skip it, except the `welcome` scenario.

## The card over the browser
CEF draws pages in its own views, above SwiftUI overlays in the window, so the card lives
in its own window, like the command bar:
- `WelcomePanel`: a borderless, transparent `NSPanel` added as a child window of the
  browser window, covering its content area, following its frame (moves and resizes with
  it). It can become key.
- Its SwiftUI content: a full-size dim layer (Deep Space at 55% with a light blur of the
  window behind it, a SwiftUI `.ultraThinMaterial`), and the `WelcomeCard` centred.
- While it is shown the browser window doesn't take clicks or keys (the panel covers it and
  is key). Esc does nothing at steps 1, 3 and 4 of the first-launch flow; at step 2 from
  File › Import, Esc is Cancel. Clicking the dim layer does nothing.
- One card at a time in the app: File › Import is disabled while any card is open or an
  import runs (today's `canImport` rule). Closing the browser window closes its card; at
  first launch that leaves `welcome.pending` set.

## Pieces
- **UsunCore `ImportFlow`** (pure, unit-tested):
  - `tiles(from: [ImportChoiceSummary]) -> [ImportTile]`: groups items by source in
    `ImportSource.allCases` order, with "3 Spaces" / "2 profiles" / "1 profile".
  - Chosen-state rules: toggling a tile sets all its items; an item change updates its tile
    (chosen when any item is on).
  - `importButtonTitle(count:)`: "Import 1 Profile", "Import 5 Profiles".
  - `ImportStage` (waiting, bookmarks, history, cookies, saving, writingCookies, done,
    failed) → `progress: Double` (0, 0.2, 0.4, 0.6, 0.8, 0.9, 1) and its status line.
  - `ImportTotals(summary:)`: summed tabs, bookmarks, history, saved passwords, Profiles
    created; the totals line, leaving out zero parts.
  - `ImportChoiceSummary` is the UI-free part of `ImportChoice` (id, source, title,
    subtitle, icon) so the grouping can be tested without AppKit.
- **`ImportController`** (app): `run` reports `ImportProgressEvent(choiceID, stage)` instead
  of a line; the steps and their order don't change (Keychain keys, read all, save each,
  write cookies each). A refused Keychain question keeps today's problem line ("Cookies
  were not imported: Keychain access to “Arc Safe Storage” was not allowed.") and the rest
  goes on.
- **`ImportFlowModel`** (app, replaces `ImportSheetModel`): step (welcome, choose,
  customize, importing, done), mode (firstLaunch, menu), tiles and items with their chosen
  state, the chips (`ImportOptions`), the running list, per-item stage and problems, the
  summary. `start()`, `stop()`, `finish()`.
- **`WelcomeCard`** (SwiftUI): the card background (starfield as a seeded `Canvas`, the
  planet rim, glow) and one view per step, sliding with `.transition(.push(from: .trailing))`.
- **`WelcomePanel`** + its presenter in `AppDelegate`: shows the card on a browser window,
  for first launch or File › Import; on finish switches the window to the first imported
  Profile (if it still exists) and clears `welcome.pending` in first-launch mode.

## Errors and edge cases
- No browser found → step 1 says Start browsing; File › Import says nothing was found.
- A chosen browser running → red "Quit …, then try again." on step 2 (no import starts).
- A Profile fails or partly fails → its row and All set show the problem in red; the others
  continue.
- Stop → everything already saved stays; All set says the rest was not imported.
- Keychain refused → that browser's logins are skipped with a problem; the rest imports.
- The window closes or the app quits mid-import → the import stops after its current step
  (today's behaviour); at first launch the welcome shows again next time.

## Testing
- Unit tests (UsunCore): `ImportFlow` grouping and order, tile/item chosen rules, button
  title, stage → progress and status lines, totals line, `welcome.pending` written only for
  a newly created database.
- Smoke `welcome` (fresh data folder, `USUN_SMOKE_WELCOME=1` lets the card show): the card
  is shown at step 1; Start fresh closes it; a relaunch doesn't show it. A second run uses
  the existing Arc import fixture: Get started → Import → All set → Start browsing creates
  the fixture's Profiles and the window shows the first.
- Smoke `import` keeps passing: it drives `ImportController` directly (not the sheet), so
  only its progress callback changes to `ImportProgressEvent`s.
- On-screen check by the user: the look of every step, and a real import from their
  browsers.
