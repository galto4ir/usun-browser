# Changelog

All notable changes to Usun Browser. Newest first. Each plan lands on `main` as one merge.

## Unreleased

### Plan 3: command bar, history and bookmarks (2026-11-27)

**New**
- Command bar: ⌘T opens it for a new tab, ⌘L (or a click on the address) edits the
  current tab's address. It finds open tabs (this profile first, then other profiles),
  archived tabs, bookmarks and history, plus commands (New Profile, Hide/Show Sidebar,
  Copy URL, Archive Tab, Bookmark This Page, Clear History…). ↑/↓ choose, Return opens,
  Esc closes. Typing an address puts "Go to" first; otherwise "Search" is last.
- The sidebar's address field is now an address pill that opens the command bar.
- History per profile, kept for a year and searchable by any part of a title or address
  (SQLite full-text search). History › Clear History… forgets the shown profile's history.
- Bookmarks per profile: Bookmarks › Bookmark This Page (⇧⌘B) toggles a bookmark.
- Search engine choice: app menu › Search Engine › Google, DuckDuckGo or Brave Search.
- Smarter addresses: a real top-level-domain list (`node.js` is a search, `nic.mn` and
  `монгол.мон` are addresses), IPv6 (`[::1]:8080`), `intranet:8080`, `example.com.`,
  spaces in paths, `/absolute/paths`, `view-source:` of any address, `mailto:` (opens Mail).

**Fixed**
- Signing in with a Google passkey crashed the app: macOS requires a Bluetooth usage
  description, now present along with camera, microphone and location descriptions.
- Redirected pages no longer leave an untitled entry in the history; a page's title is
  saved once it has loaded.
- Choosing another profile's tab in the command bar no longer leaves a blank tab behind or
  archives the chosen tab.
- Typing "close" and Return no longer archives the current tab (commands rank after this
  profile's matching tabs).
- `user:password@host` text is never sent to a search engine, and history and bookmarks
  never store a URL's user name or password.
- The command bar no longer opens on a background window when a profile is deleted.

**Tests**
- Unit tests: 169. New end-to-end smoke run `command-bar`: visits reach the history with
  their titles, and the bar finds and opens a page that is no longer open.
- Smoke runs stay in the background: they never take the screen or the keyboard.

### Plan 2B: profiles (2026-11-27)
- Several isolated Profiles (own cookies, logins, storage), switched by click, ⌥⌘1–9,
  ⌥⌘↑/↓ or a two-finger swipe on the sidebar; New/Edit Profile sheet; USUN brand look.
- DevTools: Inspect (⌥⌘I), View Source (⌥⌘U), docked right/bottom/left or in a window (⇧⌘D).

### Plan 2A: tabs (2026-11-25)
- Pinned and Today tabs saved and restored, auto-archived after 12 idle hours; ⌘T/⌘W/⌘1–9,
  reopen closed tab (⌘⇧T), rename, drag to reorder or pin.

### Plan 1: foundation (2026-11-24)
- CEF window with a sidebar, sandboxed pages, one tab, end-to-end smoke test.
