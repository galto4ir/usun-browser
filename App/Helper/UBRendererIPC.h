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
