#pragma once

// Shared by the app (UBDevToolsClient) and the renderer helper (UBRendererApp): how a
// DevTools frontend that Usun Browser hosts itself talks to the browser process.

/// Key in the DevTools browser's extra_info (a bool, true) that marks it as one of ours.
#define UB_DEVTOOLS_EXTRA_INFO_KEY "usun.devtools"

/// Renderer -> browser process message: one argument, the JSON string the frontend gave
/// DevToolsHost.sendMessageToEmbedder ({"id": n, "method": "...", "params": [...]}).
#define UB_DEVTOOLS_EMBEDDER_MESSAGE "usun.devtools.embedder"

/// Where the frontend lives; only pages under it get DevToolsHost.
#define UB_DEVTOOLS_FRONTEND_ORIGIN "devtools://devtools/"
