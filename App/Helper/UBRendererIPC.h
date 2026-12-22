#pragma once

// Messages from the renderer helper to the browser process (for page browsers, not DevTools).

/// Sent by a page's renderer process when its main frame starts loading: argument 0 is the
/// process's id (int). The tab shows that process's memory.
#define UB_RENDERER_PID_MESSAGE "usun.renderer.pid"

/// Browser → each frame of a page: is any audio or video playing, unmuted and audible?
/// A frame answers only if one is, with UB_MEDIA_PLAYING_MESSAGE (no arguments). The tab
/// isn't put to sleep then.
#define UB_MEDIA_QUERY_MESSAGE "usun.media.query"
#define UB_MEDIA_PLAYING_MESSAGE "usun.media.playing"

/// Sent by a frame whenever its document enters or leaves picture-in-picture: argument 0
/// is true while one of its videos is in the picture-in-picture window (bool).
#define UB_PIP_CHANGED_MESSAGE "usun.pip.changed"

/// Sent by a frame when its video left picture-in-picture still playing: the user chose
/// "back to tab" in the picture-in-picture window (its close button pauses the video).
/// The app shows the tab: its window, Profile and the tab itself. No arguments.
#define UB_PIP_BACK_TO_TAB_MESSAGE "usun.pip.backToTab"

/// Sent by a frame for the password manager (UBLoginScripts.h): argument 0 is what happened
/// (string), 1 the frame's address as the renderer's native code has it (string; not the
/// page's word), 2 and 3 a submitted username and password (strings), 4 to 7 a field's
/// rectangle in the frame (doubles, CSS pixels) and 8 the frame's pixel ratio (double).
#define UB_LOGIN_EVENT_MESSAGE "usun.login.event"

/// Browser → one frame: fill the login the user picked. Argument 0 is the origin it was
/// saved for ("https://example.com"), 1 the username, 2 the password (strings). The
/// renderer drops it unless the frame still shows exactly that origin.
#define UB_LOGIN_FILL_MESSAGE "usun.login.fill"

/// A frame's Notification (UBNotificationScript.h): argument 0 is "show" or "close"
/// (string), 1 the frame's address as native code has it, 2 the notification's number in
/// that page (int), 3 title, 4 body, 5 tag (strings), 6 silent (bool).
#define UB_NOTIFICATION_MESSAGE "usun.notification"

/// Set in the extra_info of Usun's tabs (not Chrome's own windows): their extension pages
/// get UBExtensionShim.h.
#define UB_TAB_EXTRA_INFO_KEY "usun.tab"

/// Browser → an extension popup's page: the shown tab's id (int), address and title.
#define UB_EXTENSION_INFO_MESSAGE "usun.extension.info"

/// An extension's page wants argument 0 (string) opened in a new tab.
#define UB_EXTENSION_OPEN_MESSAGE "usun.extension.open"

/// Browser → that frame: the notification 0 (int) got the event 1 ("show", "click"…).
#define UB_NOTIFICATION_EVENT_MESSAGE "usun.notification.event"
