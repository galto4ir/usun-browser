#pragma once

#import <AppKit/AppKit.h>

#include "include/cef_client.h"

@class UBTab;

/// The client of one tab's DevTools browser: a top-level native window that CEF owns.
/// It is deliberately separate from UBTabClient, so a DevTools browser is never a tab: it
/// is not in the engine's tab registry and the one-browser-per-tab popup rule doesn't
/// apply to it. UBEngine still holds it (from the moment it is requested until
/// OnBeforeClose), so quitting waits for DevTools browsers as well as tabs.
/// It inherits the inspected tab's request context, so it stays inside that profile.
class UBDevToolsClient : public CefClient, public CefLifeSpanHandler {
 public:
  /// UBTab registers it with UBEngine (devToolsDidOpen:) right before ShowDevTools.
  explicit UBDevToolsClient(UBTab* tab) : tab_(tab) {}
  UBDevToolsClient(const UBDevToolsClient&) = delete;
  UBDevToolsClient& operator=(const UBDevToolsClient&) = delete;

  CefRefPtr<CefLifeSpanHandler> GetLifeSpanHandler() override { return this; }

  // CefLifeSpanHandler
  bool OnBeforePopup(CefRefPtr<CefBrowser> browser,
                     CefRefPtr<CefFrame> frame,
                     int popup_id,
                     const CefString& target_url,
                     const CefString& target_frame_name,
                     WindowOpenDisposition target_disposition,
                     bool user_gesture,
                     const CefPopupFeatures& popupFeatures,
                     CefWindowInfo& windowInfo,
                     CefRefPtr<CefClient>& client,
                     CefBrowserSettings& settings,
                     CefRefPtr<CefDictionaryValue>& extra_info,
                     bool* no_javascript_access) override;
  void OnAfterCreated(CefRefPtr<CefBrowser> browser) override;
  void OnBeforeClose(CefRefPtr<CefBrowser> browser) override;
  // DoClose is not overridden: CEF's default closes the DevTools window, which is right
  // for a top-level window CEF created itself.

  /// True between OnAfterCreated and OnBeforeClose.
  bool IsOpen() const { return browser_ != nullptr; }
  /// True once OnAfterCreated ran (even if the browser has closed since).
  bool WasCreated() const { return browser_id_ != 0; }
  /// The DevTools browser while it is open.
  CefRefPtr<CefBrowser> Browser() const { return browser_; }
  /// The DevTools window, or nil when it is not open.
  NSWindow* Window() const;
  /// Gives up the engine registration of a DevTools browser that will never exist (its
  /// tab's browser closed before it was created). Safe to call more than once.
  void Abandon() { Unregister(); }
  /// Closes the DevTools window (without asking), if it is open.
  void Close() {
    if (browser_) {
      browser_->GetHost()->CloseBrowser(true);
    }
  }
  /// Called by UBEngine just before CefShutdown if this browser never reported closing.
  void ReleaseEngineObjects() { browser_ = nullptr; }

 private:
  void Unregister();

  __weak UBTab* tab_;
  CefRefPtr<CefBrowser> browser_;
  int browser_id_ = 0;  // CEF browser ids start at 1; 0 = not created yet
  IMPLEMENT_REFCOUNTING(UBDevToolsClient);
};
