# Incognito windows — design

Date: 2026-12-24. Status: approved by the user; built on `feature/incognito`.

## Goal

Browse without leaving a trace in Usun: a separate window, signed out everywhere, whose
browsing data is never saved and is gone when the last incognito window closes.

It hides browsing from other people who use this Mac's Usun. It does not hide it from
websites, an employer or the internet provider, and the start page says so.

## Use

- **⇧⌘N** or File › New Incognito Window opens one. It always opens a new window.
- New Profile moves from ⇧⌘N to **⌥⌘N**.
- The window is dark, whatever the Profiles' themes are. "Incognito" with its own icon stands
  where the Profile name does; there is no Profile bar, swipe or Profile menu.
- The start page has the search field and a short text on what is and isn't kept. No
  greeting, no top sites.
- ⌘N from an incognito window opens a normal window, on the Profile used last.
- "Open in New Window" from an incognito page opens another incognito window.
- Links from other apps, clicked notifications, the Web Store and the "what's new" link always
  open in a normal window, even when an incognito one is in front.

All incognito windows share one session. When the last one closes the session ends; the next
window starts clean. Quitting ends it too, and incognito windows never come back at launch.

## What is kept

| Data | In incognito |
|---|---|
| Cookies, logins, site storage, cache | In memory, until the session ends |
| History, bookmarks | Not recorded; their commands are off |
| Tabs | Not saved or archived. ⇧⌘T works while the window is open |
| Favorites, pinned links, folders | Starts with none; made ones are shared by the incognito windows until the session ends |
| Site icons | Shown while the tab lives, never written |
| Camera, microphone, location, clipboard, links to apps | Asked again; answers last for the session |
| Notifications | Always blocked: macOS would keep them, with the site's name |
| Passwords | Not filled, offered or saved |
| Extensions | None run; the menu is hidden |
| Crash log and crash reports | The crash is logged without the site |
| Downloads, screenshots | The files stay, without the "Where from" address |
| Ad blocking, search engine, other settings | As in normal windows |

The command bar suggests only this session's open tabs, addresses and searches, never a
Profile's history, bookmarks or tabs. A normal window never lists incognito tabs. The Task
Manager does list them, as it shows running processes; nothing there is stored.

## How

**The session.** `IncognitoSession` owns a second `ProfileManager` with a `BrowserStore` on an
in-memory database (`Database(path: ":memory:")`), one made-up Profile and one Chromium context.
The first incognito window creates it; `AppDelegate` drops it after the last one has closed.
Every window reads its data through `session.profiles`, so an incognito window has no route to
the real store. A missed check then touches the temporary store instead of the user's data.

Rejected: an `isIncognito` flag checked around the real store, where each forgotten check is a
leak.

**The engine.** `UBProfileContext` gets an explicit in-memory initializer (empty `cache_path`,
CEF's incognito mode). The existing initializer keeps refusing to fall back to memory.

**ProfileManager.** Its site icon cache becomes optional, and its context comes from a supplied
factory: on disk for Profiles, in memory for incognito.

**App-wide code.** These reach the real store directly, so each asks whether the tab is
incognito (`ProfileRecord.isIncognito`: the made-up Profile has an id no real one can have):

- `PermissionController`: uses the session's own store; refuses notifications.
- `PasswordController`: ignores the tab's login events.
- `DownloadManager`: needs to know a download came from an incognito tab, so `UBDownloadItem`
  carries it from the engine; then no "Where from" is written. The same goes for screenshots.
- `CrashReporter`: logs the crash with no host, and "Report this crash" has none either.
- `ExtensionController`: no menu and no popups.
- `AppDelegate`: its "window in front" lookups pick a normal window where a Profile is needed,
  opening one if there is none.

**Menus.** Bookmark, history, import, extension and Profile commands are disabled while an
incognito window is in front.

## Failure

- Chromium can't create the context: an alert says incognito isn't available. Never falls back
  to a normal window.
- An incognito window closes during one of its downloads: Usun asks first, as at quit, because
  a download ends with its tab and an incognito one can't be retried later.
- Usun crashes: the data was only in memory, so there is nothing to clean up.

## Limits

- macOS and Chromium may keep technical traces outside Usun's control (swap, DNS cache).
- A screenshot's file name still contains the site's name.
- Extensions can't be allowed in incognito in this version.

## Tests

Unit tests: an in-memory store starts with exactly one Profile and two are independent; a crash
report without a host; menu and shortcut changes where they are testable.

An `incognito` smoke scenario, on a data folder that already has a Profile with a cookie:

1. Open an incognito window on a local page with a unique marker in its address. The Profile's
   cookie must not be there.
2. Set a cookie and local storage, allow a permission, and download a file.
3. Open a second incognito window: it sees the cookie. The Profile doesn't.
4. Close both and open a new one: the cookie, storage and permission are gone.
5. Quit, then search the whole data folder, `cef.log` and `crashes.log` included, for the
   marker: it must appear nowhere. The download must have no "Where from".

The file search is what proves the feature, as it also covers leaks nobody thought of.
