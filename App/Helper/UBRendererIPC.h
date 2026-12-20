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
