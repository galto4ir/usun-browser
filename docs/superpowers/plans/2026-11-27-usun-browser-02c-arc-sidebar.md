# Usun Browser — Plan 2C: Arc-style Sidebar (themes, favorites, folders, icons) Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Make the sidebar look and work like Arc's, so an imported Arc Space feels at home:
- **Themes:** each Profile has its own colour, light or dark content, intensity and grain. The sidebar and window frame take that colour, slightly see-through (vibrant), as in Arc.
- **Favorites:** a grid of icon tiles above the tabs.
- **Folders:** real folders in Pinned, nested, opening and closing, with drag and drop.
- **Site icons** for every tab, including ones that haven't loaded, from a local icon cache.
- **Arc's layout:** address at the top, favorites, a small Profile label row, Pinned, a divider, New Tab, Today, and the Profile icons at the bottom.
- **The Profile's right-click menu and icon picker** (Emoji / Icon tabs), plus a theme colour editor.
- **The importer** brings in Arc's folders, favorites, theme and icons.

**Architecture:**
- **UsunCore:**
  - Schema v4:
    - profile theme columns (`ALTER TABLE ADD COLUMN`);
    - a `folders` table;
    - tabs gain `folder_id` and the new section `favorite` (the `tabs` table is rebuilt, following the migration rules in `BrowserStore.migrate`).
  - `ProfileTheme` does the colour math (sidebar background, text colours, selection), unit-tested.
  - `ProfileIcon` is an emoji or an SF Symbol name.
  - `TabList` becomes Favorites + a Pinned tree (tabs and folders) + Today.
  - `FaviconCache` stores PNGs by host under the data root, per Profile.
- **The app:**
  - `SidebarView` is rebuilt to Arc's layout.
  - The theme is applied to the window: `NSVisualEffectView` vibrancy, a colour layer and grain, with the window's appearance following light or dark.
  - New: folder and favorite interactions, the Profile context menu, the icon picker popover and the theme editor popover.
- **The importer** keeps Arc's folder tree, favorites and theme. It copies Arc's cached icons (`SidebarItemsFaviconCache/<md5(item id)>`, 32×32 PNG) into our cache.

**Tech Stack:** Swift 5 app (SwiftUI + AppKit, `NSVisualEffectView`, SF Symbols), Swift 6 UsunCore (SQLite3, CryptoKit for hashing), XCTest, smoke tests.

**Spec changes** (the user chose "like Arc" on 2026-11-27):
- §5: a light theme is now in v1 (per Profile, from its theme); the brand palette stays the default for new Profiles.
- §6.2: folders become first-class, and favorites are added.
- §11: remove "Tab folders as a first-class feature" and "A light theme" from out of scope.

**Builds on:** Plans 1–3B and 5A (all on `main`). Read before starting:
- `Packages/UsunCore/Sources/UsunCore/{Models,TabList,BrowserStore,TabArchiver}.swift` and `Import/*`;
- `App/Sources/{SidebarView,SessionViews,SidebarPeek,ProfileSlide,Theme,Grain,ProfileEditor,WindowState,TabViewModel,BrowserWindowController,AppDelegate}.swift`;
- `App/Sources/Import/ImportController.swift`.

---

## Decisions (read before starting)

- **Theme model** (`ProfileTheme`, in UsunCore, on `ProfileRecord`):
  - **`color`:** `#rrggbb` (the existing column).
  - **`appearance`:** `light` or `dark`, the content drawn over the colour: dark text on a light sidebar, or light text on a dark one. Default `dark`.
  - **`intensity`:** 0…1, how much of the colour shows. Default 0.5.
  - **`grain`:** 0…1. Default 0.3.
  - **New Profiles:** the palette colour, `dark`, 0.5, 0.3.
  - **The first Profile and existing Profiles** after migration: `dark`, intensity 0.25, grain 0.3. That is close to today's navy look.
- **Colour math** (`ProfileTheme.palette`, pure and unit-tested):
  - **Background:** a mix of a base and the colour, by intensity.
    - Light base `#F4F4F6`: background = mix(base, color, intensity × 0.55).
    - Dark base `#16161C`: background = mix(base, color, intensity × 0.85).
  - **Text:** primary text is `#1A1A1F` (light) or `#FFFFFF` (dark). Secondary text is the primary at 62% opacity, tertiary at 40%.
  - **Selection:** the selection pill follows the text actually drawn (`hasLightText`), not the appearance: white at 45% under dark text, white at 16% under white text. Where a white pill would take white text below 4.5:1 (backgrounds only just dark enough for it), it is black at 12% instead. Hover is the same at half. The contrast test also checks the primary text on the background with the pill (and hover) blended over it.
  - **Contrast:** if the WCAG contrast between primary text and background is below 4.5, switch the text to the other primary. The test proves it never goes below 4.5.
  - **Vibrancy:**
    - The window has `isOpaque = false` and a clear background.
    - An `NSVisualEffectView` (`.sidebar` material, `.behindWindow` blending, the state following the window) sits under everything.
    - The palette background is drawn over it at 88% opacity, so the desktop shows through a little, as in Arc.
    - The grain is drawn at `grain × 0.25` opacity.
    - The web content keeps its own opaque, rounded card.
  - **Appearance:** the window's `appearance` follows the theme (`.aqua` for light, `.darkAqua` for dark) and switches with the Profile. The command bar and the app's own sheets (New / Edit Profile, import) stay dark (`.darkAqua`) whatever the theme: their content is designed dark. System alerts on the window follow the window.
  - **Arc import mapping:**
    - `color` = `windowTheme.background.single._0.style.color._0.blendedSingleColor._0.color` (RGB → hex);
    - `appearance` = `contentOverBackgroundAppearance` (`light` or `dark`);
    - `intensity` = `modifiers.intensityFactor`;
    - `grain` = `modifiers.noiseFactor`.
    - With no `windowTheme`, the defaults apply, with the next palette colour.
- **Profile icons** (`ProfileIcon`, stored in the existing `icon` column):
  - An emoji is stored as itself, as today.
  - An SF Symbol is stored as `symbol:<name>`, for example `symbol:star.fill`. The picker's Icon tab offers a fixed list of 64 symbols in the order of Arc's picker: star, bookmark, heart, flag, bolt, triangle, asterisk, bell, lightbulb, shapes, squares, dots, layers, cylinder, tray, copies, folder, archivebox, calendar, envelope, checkmark.square, doc, book, bubble, person.2, terminal, hammer, square, drop, circle, moon, sun, globe, leaf, cloud, pawprint, basket, gift, bed, fork.knife, dumbbell, airplane, music.note, paintpalette, video, bandage, chevron.left.forwardslash.chevron.right, baseball, cloud (outline), map, flame, pizza… Use real SF Symbol names, `.fill` where one exists; the list lives in one Swift array.
  - **Arc's `{"icon": "<name>"}`** becomes `symbol:<name>` if `NSImage(systemSymbolName:)` knows it, else `<name>.fill`. A small mapping table covers names SF Symbols lacks (`planet` → `globe.americas.fill`). Otherwise the next palette emoji.
  - The trash button in the picker clears the icon to the default: the first letter of the Profile's name in a circle.
- **Favorites** (`TabSection.favorite`):
  - **Scope:** per Profile. Arc keeps them per Arc profile; the import gives them to the first chosen Space of that profile, as now.
  - **Grid:** tiles in a 4-column grid under the address, each a rounded 52-pt tile with the site icon centered. The selected tile shows the selection pill. A favorite is a real tab: clicking selects it, and it never archives.
  - **Adding and removing:** the context menu has "Add to Favorites" (a tab) and "Remove from Favorites" (a tile). You can also drag a tab onto the grid or a tile out of it.
  - **Closing unloads:** as in Arc, ⌘W, the tile's "Unload Tab" and a middle-click on a tile close the favorite's browser but keep the favorite; it loads its saved URL again when selected, and the selection moves on as for a closed tab. Only "Remove from Favorites" removes it.
- **Folders:**
  - **The `folders` table:** `id TEXT PK`, `profile_id` (FK `ON DELETE CASCADE`), `parent_id` (NULL = top level, FK to `folders(id)` `ON DELETE CASCADE`), `title`, `position`, `is_open`.
  - **Where folders live:** in Pinned only, as in Arc.
  - **Ordering:** the children of a parent (tabs and folders) share one position sequence.
  - **A tab's folder:** `tabs.folder_id` is NULL at top level. Only pinned tabs may have a folder.
  - **The look:**
    - a folder row shows a folder icon (`folder` / `folder.fill` when open) and its title;
    - clicking toggles it open, and the state is saved;
    - children are indented 14 pt per level;
    - an empty open folder shows a muted "Empty" line.
  - **Actions:**
    - **New Folder:** in the Profile and tab context menus. It is created at the top of Pinned, or inside the folder that was right-clicked, then renamed in place.
    - **Rename:** double-click, as for tabs.
    - **Delete:** the context menu. If the folder holds tabs, it asks first ("Delete “BC” and its 5 tabs?"), then closes them and their browsers.
    - **Drag:** a tab or folder dropped onto a folder goes inside; dropped between rows it goes before that row (same parent). A folder can't be dropped into itself or its own subfolders.
  - **⌘1–9 order:** favorites, then Pinned depth-first (closed folders included), then Today. ⌘9 is the last tab.
  - **Archiving:** unchanged. Only Today tabs archive.
- **Site icon cache** (`FaviconCache`):
  - **Location:** `<data root>/Favicons/<profileID>/<sha256(host)>.png`. One file per host, which is enough at this size. A Profile's icons are deleted with the Profile, as part of the existing pending-folder deletion.
  - **When it's written:** when a tab's favicon changes. The app saves it as PNG, at most 64 × 64, only for http and https pages, and only if it changed.
  - **When it's read:** for every row or tile whose tab has no live favicon (unloaded or restored tabs), by its URL's host. A miss shows the generic globe.
  - **The import** copies Arc's `SidebarItemsFaviconCache/<md5(itemID lowercased)>` files. They are 32×32 PNGs; verified on a real install, 72 of 73 tabs match. Each goes in by the imported tab's host, through a copy, only if it is a valid PNG under 64 KB. Nothing is fetched from the network.
- **Layout (top to bottom, as in Arc):**
  1. **The traffic-light row** with the sidebar toggle and Back / Forward / Reload.
  2. **The address pill**, full width, with the shield.
  3. **The favorites grid** (hidden when empty).
  4. **The Profile label row:** a small icon and name in secondary text. Hover shows a "…" button that opens the Profile menu; right-click anywhere on it opens the same menu.
  5. **Pinned:** the tree.
  6. **A thin divider** with "Clear" (Today), as now.
  7. **"+ New Tab".**
  8. **Today.**
  9. **The Profile icons row** at the bottom: icons or emoji at 15 pt, the current one in a selected pill, and "+".

  The big title row with the slider button goes away; editing is reached through the Profile menu and ⌘,. Rows are 32 pt high with Inter 13.5 medium, a 16-pt favicon, 10-pt corner radius, and text in the theme's primary and secondary colours.
- **The Profile context menu** (right-click on the Profile label row, on the sidebar's empty area, or on a Profile icon):
  - Change Profile Icon…, Rename Profile…, Edit Theme Color…;
  - a separator, New Folder;
  - a separator, Edit Profile… (⌘,, the existing sheet);
  - a separator, Delete Profile….

  **The icon picker popover:** an Emoji | Icon segmented control and a trash button, as in Arc. The Emoji tab is the palette's emoji plus a "More…" button for the system emoji picker; the Icon tab is the grid of 64 symbols.

  **The theme editor popover:**
  - a row of palette colour swatches and a system colour well;
  - Light / Dark;
  - an Intensity slider and a Grain slider;
  - a live preview, since the sidebar updates as you drag.
  It saves on close.

## File map

```
Packages/UsunCore/Sources/UsunCore/
  ProfileTheme.swift      create: theme fields, palette math, contrast
  ProfileIcon.swift       create: emoji / symbol, the 64-symbol list, Arc name mapping
  Folders.swift           create: FolderRecord
  TabList.swift           modify: favorites + pinned tree + today
  Models.swift            modify: ProfileRecord theme, TabSection.favorite, TabRecord.folderID
  BrowserStore.swift      modify: schema v4, folders, theme columns
  FaviconCache.swift      create
  TabArchiver.swift       check: only Today
  Import/ArcSidebar.swift, Import/Importer.swift, Import/ImportModels.swift   modify: tree, favorites, theme, icons
Tests: ProfileThemeTests, ProfileIconTests, TabListTests (tree), BrowserStoreTests (v4), FaviconCacheTests, ArcSidebarTests, ImporterTests
App/Sources/
  ThemeBackground.swift   create: vibrancy + colour + grain (replaces ProfileBackground/SidebarPanel tint use)
  SidebarView.swift       rewrite: Arc layout, tree rows, folders, favorites grid
  FavoritesGrid.swift     create   FolderRow.swift  create
  ProfileMenu.swift       create: the context menu actions
  IconPicker.swift        create   ThemeEditor.swift  create
  TabViewModel.swift      modify: cached favicon
  WindowState.swift       modify: folder/favorite operations, shortcut order
  BrowserWindowController.swift / SessionViews.swift / SidebarPeek.swift / ProfileSlide.swift   modify: theme per profile
  Import/ImportController.swift   modify: folders, favorites, theme, icons
App/Sources/SmokeRunner.swift, scripts/smoke.sh, scripts/make-import-fixture.py   modify
docs (spec §5/§6.2/§11), README, CHANGELOG   modify
```

---

### Task 1: Theme and icon model (core), schema v4 part 1

- [ ] **Tests first:**
  - `ProfileThemeTests`:
    - the defaults;
    - the palette for light and dark at intensities 0, 0.5 and 1;
    - the contrast floor (property test over 200 random colours × both appearances × 5 intensities, every result ≥ 4.5:1);
    - hex parsing.
  - `ProfileIconTests`:
    - emoji versus `symbol:` round-trip;
    - the list has 64 unique names;
    - Arc mapping (`square` → `symbol:square.fill` if that exists; `planet` → `symbol:globe.americas.fill`; an unknown name → nil).

    Symbol existence is checked through an injectable `exists: (String) -> Bool`, so the core stays AppKit-free. The app passes `NSImage(systemSymbolName:)`.
  - `BrowserStoreTests`:
    - a v3 store migrates to v4 with theme columns at the defaults above;
    - theme fields round-trip through `insertProfile` / `updateProfile`;
    - the profiles' tabs survive.
- [ ] **Implement:**
  - `ProfileTheme` (`appearance`, `intensity`, `grain`, `palette(color:) -> ThemePalette` with RGB components and alphas);
  - `ProfileIcon`;
  - the `ProfileRecord` fields `appearance`, `intensity`, `grain`, with defaults in the init;
  - the v4 migration part 1: `ALTER TABLE profiles ADD COLUMN …` with defaults.
- [ ] `swift test` → 0 failures. Commit: `feat(core): profile themes (appearance, intensity, grain) and symbol icons`.

### Task 2: Favorites and folders (core), schema v4 part 2

- [ ] **Tests first:**
  - **`TabListTests`:**
    - building from records plus folders;
    - `favorites`, `pinnedTree`, `today`;
    - adding a folder (top level, inside a folder) and renaming it;
    - toggling open;
    - moving a tab into a folder, out of it, and to favorites and back;
    - moving a folder into a folder, refused into itself or its descendants;
    - deleting a folder returns the tab ids it held;
    - positions are always 0…n-1 per parent;
    - `tab(forShortcut:)` in the decided order;
    - `neighbor`;
    - `selectionAfterRemoving` across folders.
  - **`BrowserStoreTests`:**
    - v4 part 2: rebuilding `tabs` with `folder_id` and section `favorite` keeps every row and passes `foreign_key_check`;
    - `replaceOpenTabs(profileID:with:folders:)` saves tabs and folders in one transaction;
    - deleting a profile cascades its folders;
    - a folder can't have a parent in another profile (precondition).
  - **`TabArchiverTests`:** favorites and pinned tabs inside folders never archive.
- [ ] **Implement:**
  - `FolderRecord`;
  - `TabSection.favorite`;
  - `TabRecord.folderID`;
  - the `TabList` tree API, keeping the existing API working for `pinned`/`today`/`all` (`all` is favorites + pinned depth-first + today);
  - the store:
    - `folders(profileID:)` and the new `replaceOpenTabs` overload. The old one keeps working: no folders, which means none are deleted.
    - Migration part 2: foreign keys off before BEGIN; create `tabs_new` with the new CHECK (`'favorite','pinned','today','archived'`) and `folder_id REFERENCES folders(id) ON DELETE SET NULL`; copy; drop; rename; recreate the index; `foreign_key_check` must return nothing; then turn foreign keys back on.
- [ ] `swift test`. Commit: `feat(core): favorites and nested folders in the tab list and store (schema v4)`.

### Task 3: Site icon cache (core)

- [ ] **Tests first** (`FaviconCacheTests`):
  - write and read by host;
  - `www.` is not stripped (host as is);
  - an invalid PNG is refused;
  - more than 64 KB is refused;
  - `removeProfile` removes its folder;
  - non-http(s) URLs are ignored.
- [ ] **Implement** `FaviconCache(root:)` with `pngData(forURL:profileID:)`, `store(_:forURL:profileID:)` and `removeProfile(_:)`, using CryptoKit SHA-256. It checks the 8-byte PNG signature.
- [ ] **Wire it** into `AppPaths` (`favicons` folder) and into the pending-profile deletion at launch (ProfileManager).
- [ ] Commit: `feat(core): per-profile site icon cache`.

### Task 4: Import folders, favorites, theme and icons from Arc

- [ ] **`ArcSidebar`:**
  - keep the tree: `Space.pinned: [ArcNode]` (`.tab(ImportedTab)` / `.folder(title, children)`), `today: [ImportedTab]`, `favorites` per folder as now;
  - read `theme` (the mapping in Decisions) and the icon name;
  - give each tab its Arc item id, for the icon cache.
- [ ] **`ImportedProfile`** gains the tree, `favorites`, `theme` and `icon` (emoji or symbol).
- [ ] **`Importer`** writes folders and tabs with the right parents and positions, favorites as `.favorite`, and the theme fields.
- [ ] **`ImportController`:**
  - map Arc's icon names with the app's symbol check;
  - copy each Arc tab's cached icon (`SidebarItemsFaviconCache/<md5(id)>`, through `ImportFiles.withCopy`) into `FaviconCache` by host.
- [ ] **Tests:**
  - the parser's tree (nested folders, cycles, unknown ids) and theme fields;
  - the importer's folders, positions, favorites and theme;
  - the fixture script gains a folder with a nested folder, a theme and a cached icon PNG;
  - the import smoke checks the folder tree, the theme fields and that the cached icon exists for the tab's host.
- [ ] Commit: `feat(import): Arc folders, favorites, theme and site icons`.

### Task 5: The theme in the window (app)

- [ ] **`ThemeBackground`:** an `NSViewRepresentable` with an `NSVisualEffectView` plus a SwiftUI layer for the palette background colour at 88%, plus `Grain.tile` at `grain × 0.25`. It replaces `ProfileBackground`/`SidebarPanel` in `SessionBackground` and `SessionSidebar`, and it keeps the slide blending of `SlideTint`, which blends the palette colours.
- [ ] **The window:** `isOpaque = false`, `backgroundColor = .clear`, and `appearance` set from the shown Profile on every switch. The command bar panel and the app's own sheets stay dark (see Decisions, Appearance).
- [ ] **Text and controls:**
  - every sidebar text colour comes from a `@Environment(\.themePalette)` value, set at the session level from the current Profile;
  - `Theme.foreground`/`muted`/`selectionFill`/`rowHover` are no longer used in the sidebar;
  - the command bar keeps its dark style.
- [ ] **Checks:** `make build`; smoke passes. Add a smoke check that the window's appearance matches the Profile's theme after a switch (profiles scenario: the second profile is created `light`).
- [ ] Commit: `feat(app): per-profile themes with vibrancy, as in Arc`.

### Task 6: Arc layout, favorites grid and folder rows (app)

- [ ] **Rebuild `SidebarView`** to the layout in Decisions: `FavoritesGrid`, the Profile label row, the Pinned tree with `FolderRow` (recursive, indentation), divider, New Tab, Today.
- [ ] **Favicons:** `TabViewModel` shows its cached favicon when it has no live one (it reads `FaviconCache` on init and when its URL's host changes) and saves live favicons into the cache.
- [ ] **Remove** the old title row.
- [ ] **`SidebarPeek`** draws the same layout from a snapshot (favorites as tiles, folders closed or open as saved).
- [ ] **Swipe exclusions:** the favorites grid is not excluded.
- [ ] **Checks:** `make build && make smoke`.
- [ ] Commit: `feat(app): Arc layout: favorites grid, folders, profile label row, cached site icons`.

### Task 7: Folder and favorite interactions (app)

- [ ] **`WindowState` operations** (each saves):
  - `newFolder(in:)` (starts renaming), `renameFolder`, `toggleFolder`, `deleteFolder` (asks via the window when it holds tabs, then closes them);
  - `moveTab(_:toFolder:index:)`, `moveFolder`;
  - `addToFavorites` / `removeFromFavorites`.
- [ ] **Context menus:**
  - a tab: Add to Favorites / Remove from Favorites, Move to Folder ▸ (the folders, plus New Folder), Pin/Unpin, Rename, Close;
  - a folder: New Folder Inside, Rename, Delete.
- [ ] **Drag and drop:** onto a folder row (inside), between rows (before), onto the grid (favorites), out of the grid (pinned). Refusing invalid moves is the TabList's job.
- [ ] **Shortcut order:** favorites, then Pinned depth-first, then Today.
- [ ] **Smoke:**
  - the session scenario saves a folder with one tab and a favorite;
  - the check run restores them (structure, open state, favorite) and the shortcut order.
- [ ] Commit: `feat(app): folders and favorites: create, rename, delete, drag, ⌘1–9`.

### Task 8: Profile context menu, icon picker and theme editor (app)

- [ ] **`ProfileMenu`:** an NSMenu (or a SwiftUI `.contextMenu`) on the Profile label row, the sidebar's empty area and the Profile icons. It has the items in Decisions, with actions through the existing AppDelegate profile paths (rename uses the editor sheet with the name field focused, or an inline rename on the label row; choose inline, as in Arc).
- [ ] **`IconPicker`:** a popover anchored on the label row or the icon, with an Emoji | Icon segmented control, the trash button, the grid (64 symbols in 8 columns, the selected one highlighted, as in the screenshot), and the Emoji tab with "More…" calling `NSApp.orderFrontCharacterPalette`.
- [ ] **`ThemeEditor`:** a popover with the swatches, a colour well, Light | Dark, and the Intensity and Grain sliders, all live. It saves on close.
- [ ] **Profile icons and "first letter":** profile icons render symbols, emoji, or the first-letter circle.
- [ ] **`ProfileEditorView`** gains the same theme controls (an Appearance picker and the sliders), for parity.
- [ ] **Checks:** `make build && make smoke`.
- [ ] Commit: `feat(app): profile menu, icon picker (emoji / icon) and theme editor`.

### Task 9: Docs

- [ ] **Spec:** §5 (themes per Profile, light allowed, vibrancy); §6.1 (the new layout); §6.2 (favorites, folders); §11 (remove folders and light theme from out of scope).
- [ ] **README:** features and shortcuts (favorites, folders, the Profile menu).
- [ ] **CHANGELOG:** a "Plan 2C" section.
- [ ] **Plan series:** add a 2C row (done).
- [ ] **Full check:** `make test && make smoke`.
- [ ] Commit: `docs: Arc-style sidebar in spec and README; Plan 2C done`.
- [ ] **Manual check for the human:**
  1. Re-import an Arc Space. Its folders, favorites tiles, colour (light or dark) and icons match Arc's.
  2. Switch Profiles: the sidebar colour slides, and light and dark text switch correctly.
  3. Right-click the Profile label: change the icon (Emoji / Icon), rename, and edit the theme (live).
  4. Create, rename, open and close a folder; drag tabs in and out; add a favorite; restart, and everything is restored.
