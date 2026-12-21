# Library redesign: Arc layout, wider while open, Suggest page

Date: 2026-12-21. Replaces the look of the Library from
`2026-12-21-library-downloads-design.md`; downloads, the folder watcher and file actions
are unchanged.

## Goal

The Library looks and works like Arc's: a column of section tiles on the left, the list on
the right. It stays in the sidebar, which widens while the Library is open. A new 💡
Suggest button shows the user's web page `https://usun.galto4ir.dev/contact` (a form for
feature ideas) inside the Library.

## Width

- Opening the Library animates the sidebar to the **Library width**: the larger of the
  sidebar width and the saved Library width (default **420 pt**, range 320–640).
  Closing animates back to the sidebar width.
- The page moves over (its leading edge follows), as when the user drags the edge.
- Dragging the edge while the Library is open changes and saves the Library width
  (setting `library.width`), not the sidebar width. Double-click resets it to 420.
- With the sidebar hidden and slid out over the page, the overlay uses the Library width.
- Rule in UsunCore (`SidebarWidth.library(sidebar:saved:)`), unit-tested.

## Layout

- Background: the profile's theme, as the rest of the sidebar. The traffic lights row
  stays at the top.
- **Section column**, 96 pt: tiles for **Media** and **Downloads** (SF Symbol 20 pt over
  an 11 pt semibold label, 12 pt corner radius). Selected: white 16 % fill. Hover: white
  8 % fill and a slight scale (1.03), spring.
- Bottom of the column: **←** (closes the Library) and **💡 Suggest** (lightbulb symbol
  with a soft Astral Blue glow; hover pops it up a little; selected: glow stronger and the
  tile fill). Tooltips "Back" and "Suggest a feature".
- **Right side**, by section:
  - **Downloads**: search field "Search Downloads…" and a **Filter** menu (All, Images,
    Videos, Documents, Archives; the button shows the choice when not All). Then a
    "Downloading" group (name, "62% · 18.3 of 29.5 MB · 2.1 MB/s", glowing Astral Blue
    progress bar, pause/resume and cancel on hover, Retry after a failure), then date
    groups as now. Rows: thumbnail, name, "Kind from host"; hover highlight and a Show in
    Finder button; click opens, drag out, right-click menu as now.
  - **Media**: search field "Search Media…" and the same Filter limited to All, Images,
    Videos; month groups; square tiles (3 a row at 420 pt), ▶ badge on videos; hover lifts
    the tile and shows the name at the bottom on a dark gradient.
  - **Suggest**: title "Suggest a feature", then the page in a web view filling the rest.

## Suggest page

- A `UBTab` in the current profile, created when 💡 is first chosen, closed when the
  Library closes (no memory cost otherwise). Not in the tab list; TabSleeper does not see it.
- Thin Astral Blue progress line while loading.
- If the load fails or the page answers with an HTTP error (now: 404), a message
  replaces the page: "The suggestions page isn't available right now." with **Try Again**.
- A link to another site, or a page asking for a new window, opens as a normal tab.
- The address is one constant (`LibraryModel.suggestURL`).

## Testing

- Unit: `SidebarWidth.library` (max rule, clamp, parse of the saved value).
- Snapshots (USUN_SNAPSHOT_REVEAL `library`, `media`, new `suggest`) at 420 pt, including the
  error message for the current 404.
- Smoke: `download` and the others unchanged.
