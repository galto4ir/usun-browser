#pragma once

#include <set>

#include "include/cef_app.h"

/// The CefApp of the renderer helper. It does one thing: in a browser that the main app
/// created as a docked or windowed DevTools frontend (extra_info "usun.devtools"), it
/// gives the DevTools page what Chromium's own DevTools window would: the native
/// `DevToolsHost` object and Chromium's devtools_compatibility.js, before the page's own
/// scripts run. Every embedder call then goes to the browser process as a process
/// message, where UBDevToolsClient answers it. Other browsers are left untouched.
class UBRendererApp : public CefApp, public CefRenderProcessHandler {
 public:
  UBRendererApp() = default;
  UBRendererApp(const UBRendererApp&) = delete;
  UBRendererApp& operator=(const UBRendererApp&) = delete;

  CefRefPtr<CefRenderProcessHandler> GetRenderProcessHandler() override { return this; }

  void OnBrowserCreated(CefRefPtr<CefBrowser> browser,
                        CefRefPtr<CefDictionaryValue> extra_info) override;
  void OnBrowserDestroyed(CefRefPtr<CefBrowser> browser) override;
  void OnContextCreated(CefRefPtr<CefBrowser> browser,
                        CefRefPtr<CefFrame> frame,
                        CefRefPtr<CefV8Context> context) override;

 private:
  std::set<int> devtools_browsers_;
  IMPLEMENT_REFCOUNTING(UBRendererApp);
};
