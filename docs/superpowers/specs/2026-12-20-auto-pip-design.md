# Automatic picture-in-picture — design

Date: 2026-12-20. Status: built on `feat/auto-pip`.

## Goal

A video playing in a tab the user stops seeing goes to a floating, resizable
picture-in-picture window. When the user comes back to the tab, it returns to the page by
itself. While a video is in picture-in-picture, the sidebar's bottom section lists it.
From that row the user can go back to the tab or close the picture-in-picture window.

## When a tab is "seen"

A window's shown tabs are the selected tab, or every pane of its split. They are seen
while the window is in front: the app is active and not hidden, and the window is main,
visible and not minimised. Each of these makes a shown tab unseen, so its playing video
goes to picture-in-picture:

- switching tab, or switching to a tab outside the split;
- switching Profile;
- switching to another app, or hiding Usun;
- minimising the window, or making another Usun window main.

Moving focus between panes of the same split changes nothing: both panes stay visible.
Seeing the tab again brings any of its videos back from picture-in-picture, including one
the user sent there.

## Which video

Only the main frame's largest video is eligible. It must be playing, unmuted with volume
above 0, have frames (readyState ≥ 2), measure at least 200×120 points, and not be marked
`disablePictureInPicture`. If a video is already in picture-in-picture, nothing happens.

## How (CEF)

- `requestPictureInPicture()` needs a user gesture. The app sends the script with DevTools
  `Runtime.evaluate` and `userGesture: true`, using `CefBrowserHost::ExecuteDevToolsMethod`.
  Verified in CEF 158 with Alloy-style child views: Chromium opens its own floating
  picture-in-picture window (`NativeWidgetMacFramelessNSWindow`). It can be resized and
  has Chromium's controls.
- Leaving picture-in-picture needs no gesture. `exitPictureInPicture()` runs in every
  frame with `ExecuteJavaScript`.
- Close (the sidebar's close button) pauses the video, then exits picture-in-picture,
  like Chromium's own close button.
- State: every page frame watches `enterpictureinpicture` and `leavepictureinpicture`
  (capture listeners on `document`). It reports through a native V8 function as
  `usun.pip.changed(bool)`. `UBTab.isInPictureInPicture` is true while any frame
  reports true. It is cleared when a new document starts loading, on a crash, and when
  the browser closes.

## Window placement

When a picture-in-picture window appears, Usun sets its `collectionBehavior` to
`canJoinAllSpaces` and `fullScreenAuxiliary`, so it follows the user to every Space and
shows over full-screen apps. It also puts the window, once, in the top-right corner of
the visible area of the screen under the pointer, inset 16 pt. The window is recognised
as Chromium's frameless widget window at floating level or above that isn't a browser
window. Usun checks again at 0.1, 0.3 and 0.8 s, because the window can appear after
the page reports picture-in-picture.

## Back to tab

Chromium's "back to tab" button ends picture-in-picture without pausing the video. Its
close button pauses the video first. The page's watch script waits 250 ms after
`leavepictureinpicture`. If the video is still playing and out of picture-in-picture, it
sends `usun.pip.backToTab`. The window holding the tab does nothing if the user already
sees the tab, for example after an automatic return. Otherwise it un-minimises the
window, activates Usun, brings the window forward (macOS moves to its Space and screen),
switches to the tab's Profile and selects the tab.

## Pieces

- `UsunCore/AutoPictureInPicture`: pure policy. It compares the tabs seen at the last look
  with the tabs seen now, giving `leaving` and `returning`. Unit-tested.
- `UBTab`: `enterPictureInPicture`, `exitPictureInPicture`, `closePictureInPicture` and
  `isInPictureInPicture`.
- Renderer helper: the picture-in-picture watch script and its native reporter.
- `BrowserWindowController.updatePictureInPicture()`: runs after every pane layout
  (selection, split, Profile switch), on window main and miniaturise changes, and on app
  active and hide changes.
- `PictureInPictureTracker` and `PictureInPictureStack`: the sidebar rows, above the
  memory line. Clicking a row goes back to the tab, switching Profile if needed. ✕ closes
  picture-in-picture.
- Setting: App menu › Automatic Picture in Picture. It is on by default and saved as
  `autoPictureInPicture.enabled`. When it is off, nothing goes to picture-in-picture
  automatically, but videos still come back when their tab is seen.
- Sleeping tabs: a tab in picture-in-picture is never put to sleep, even when muted.
- Smoke scenario `pip`, with `tests/Fixtures/pip.html`.

## Limits

- Chromium has one picture-in-picture window at a time. Entering a second one replaces
  the first, so the stack usually holds one row.
- Videos inside iframes, for example embedded YouTube players, are not sent
  automatically: only the main frame is searched. They are listed and brought back if
  they enter picture-in-picture some other way.
- Muted autoplay videos (feeds, ads) are never sent.
- To test on screen: Chromium's "back to tab" button in the picture-in-picture window,
  and whether clicking the picture-in-picture window while in another app makes the
  video return. That window may activate Usun.
