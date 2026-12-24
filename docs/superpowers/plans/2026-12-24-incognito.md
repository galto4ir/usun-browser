# Incognito windows — implementation plan

Spec: `docs/superpowers/specs/2026-12-24-incognito-design.md`. Built in one session on
`feature/incognito`; each task ends with a build or test run.

- [x] **1. Core.** `ProfileRecord.incognito` (id `incognito`, which no real Profile can have),
  `ProfileRecord.isIncognito(_:)`, `BrowserStore.incognito()` on `:memory:`. Unit tests first.
- [x] **2. Engine.** `UBProfileContext initInMemory`; `UBDownloadItem.isIncognito`.
- [x] **3. Session.** `ProfileManager.incognito()`: in-memory store and context, no icon cache.
  `WindowSession` gives its windows no history and no bookmarks. `AppDelegate` starts the
  session with the first window and drops it after the last.
- [x] **4. App-wide code.** Permissions, notifications, passwords, downloads, screenshots, crash
  log, and AppDelegate's window lookups.
- [x] **5. UI.** Menu items and shortcuts, command bar, sidebar label and bottom bar, start page,
  extensions panel, question on closing during a download.
- [x] **6. Smoke scenario** `incognito`, with a marker search of the whole data folder and a
  control marker proving the search finds what normal browsing leaves.
- [x] **7. Full tests, snapshots, README and CHANGELOG.**
