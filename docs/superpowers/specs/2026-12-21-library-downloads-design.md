# Library: Downloads and Media — design (2026-12-21)

Arc-style Library in the sidebar. Before this, Usun had no CefDownloadHandler, so CEF
(Alloy style) cancelled every download silently.

## Decisions (user, 2026-12-21)
- Save straight to `~/Downloads`, no dialog; a taken name becomes `name (1).ext`, `(2)`…
- The Downloads list shows the whole `~/Downloads` folder (other apps' files too).
- Media = image and video files in `~/Downloads`, as a thumbnail grid.
- The Library fills the sidebar (like Create a Profile); opened from the bottom-left
  slot of the profile bar, or ⇧⌘J.

## Engine
- `UBTabClient` returns one shared `CefDownloadHandler` (UBDownloadHandler).
- `CanDownload` → true. `OnBeforeDownload` → `Continue(~/Downloads/<unique name>, false)`.
- `OnDownloadUpdated` → `UBDownloads` (ObjC singleton): id, name, path, url, received,
  total, speed, percent, state (inProgress, paused, complete, cancelled, failed). It keeps
  each item's CefDownloadItemCallback for pause / resume / cancel, and a weak UBTab for
  Retry (StartDownload on that tab's host; if the tab is gone, Swift opens the URL in a new tab).
- On completion the source URL is written to the file's `com.apple.metadata:kMDItemWhereFroms`
  (what Finder's "Where from" shows); a cancelled item's partial file is removed.
- Info.plist: `NSDownloadsFolderUsageDescription`.

## App
- `DownloadManager` (@MainActor, ObservableObject, shared): active downloads (memory only),
  the folder listing (newest first, hidden skipped), refreshed by a DispatchSource folder
  watcher; `hasUnseenFinished` for the button's dot.
- UsunCore `DownloadsLibrary`: unique file name, date sections (Today, Yesterday,
  "N days ago", older by month), kind filter (all, images, videos, documents, archives),
  search, "Kind from host" subtitle, progress text "42% · 18.3 of 43.6 MB · 2.1 MB/s". Unit tested.
- `LibraryPanel` overlays the sidebar panel: back arrow, Media | Downloads switch, search and
  kind filter, active downloads on top (progress bar, pause/resume, cancel, retry), then the
  grouped list with Quick Look thumbnails. Click opens; context menu: Open, Show in Finder,
  Copy, Move to Trash; files drag out.
- `LibraryButton` in the profile bar's left slot: tray icon, progress ring while downloading,
  blue dot for an unseen finished download.
- Quit with downloads running asks "Cancel N downloads and quit?".
- No access to `~/Downloads`: message + button to Privacy & Security.

## Testing
- Unit tests for DownloadsLibrary.
- Smoke `download`: download.html links a file with Content-Disposition (served by the smoke
  script's local server); USUN_SMOKE_DOWNLOADS_DIR points the save folder at a temp folder;
  pass when the file arrives complete and a second download of the same name gets " (1)".
