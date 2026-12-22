#pragma once

#include <map>
#include <set>
#include <string>
#include <utility>

#include "include/cef_app.h"

/// The CefApp of the renderer helper. It does one thing: in a browser that the main app
/// created as a docked or windowed DevTools frontend (extra_info "usun.devtools"), it
/// gives the DevTools page what Chromium's own DevTools window would: the native
/// `DevToolsHost` object and Chromium's devtools_compatibility.js, before the page's own
/// scripts run. Every embedder call then goes to the browser process as a process
/// message, where UBDevToolsClient answers it.
/// For every other browser it only tells the browser process, each time the main frame
/// starts loading, which process the page runs in (for the tab's memory figure), and
/// answers whether a frame plays sound (sleeping tabs), and it finds and fills login forms
/// for the password manager, and passes pages' notifications on.
class UBRendererApp : public CefApp, public CefRenderProcessHandler, public CefLoadHandler {
 public:
  UBRendererApp() = default;
  UBRendererApp(const UBRendererApp&) = delete;
  UBRendererApp& operator=(const UBRendererApp&) = delete;

  CefRefPtr<CefRenderProcessHandler> GetRenderProcessHandler() override { return this; }
  CefRefPtr<CefLoadHandler> GetLoadHandler() override { return this; }

  // CefLoadHandler (in the renderer)
  void OnLoadStart(CefRefPtr<CefBrowser> browser,
                   CefRefPtr<CefFrame> frame,
                   TransitionType transition_type) override;

  void OnBrowserCreated(CefRefPtr<CefBrowser> browser,
                        CefRefPtr<CefDictionaryValue> extra_info) override;
  void OnBrowserDestroyed(CefRefPtr<CefBrowser> browser) override;
  bool OnProcessMessageReceived(CefRefPtr<CefBrowser> browser,
                                CefRefPtr<CefFrame> frame,
                                CefProcessId source_process,
                                CefRefPtr<CefProcessMessage> message) override;
  void OnContextCreated(CefRefPtr<CefBrowser> browser,
                        CefRefPtr<CefFrame> frame,
                        CefRefPtr<CefV8Context> context) override;

  void OnContextReleased(CefRefPtr<CefBrowser> browser,
                         CefRefPtr<CefFrame> frame,
                         CefRefPtr<CefV8Context> context) override;

 private:
  /// Replaces the page's Notification (UBNotificationScript.h) before its scripts run.
  void InstallNotifications(CefRefPtr<CefFrame> frame);

  /// chrome-extension: pages: see UBExtensionShim.h.
  void InstallExtensionShim(CefRefPtr<CefBrowser> browser, CefRefPtr<CefFrame> frame);

  struct ExtensionInfo {
    int tab_id = 0;
    CefString url, title;
  };
  std::set<int> tab_browsers_;
  std::map<int, ExtensionInfo> extension_info_;
  std::set<int> devtools_browsers_;
  /// By frame: what fires an event on one of its page's notifications.
  std::map<std::string, std::pair<CefRefPtr<CefV8Context>, CefRefPtr<CefV8Value>>> notifications_;
  IMPLEMENT_REFCOUNTING(UBRendererApp);
};
