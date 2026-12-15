#pragma once

// Messages from the renderer helper to the browser process (for page browsers, not DevTools).

/// Sent by a page's renderer process when its main frame starts loading: argument 0 is the
/// process's id (int). The tab shows that process's memory.
#define UB_RENDERER_PID_MESSAGE "usun.renderer.pid"
