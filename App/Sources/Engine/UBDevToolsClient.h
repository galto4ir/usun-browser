#pragma once

#import <AppKit/AppKit.h>

#include <set>
#include <string>

#include "include/cef_client.h"
#include "include/cef_devtools_message_observer.h"
#include "include/cef_registration.h"

#import "UBTab.h"

/// Hosts one tab's DevTools frontend in a browser of our own, so DevTools can live inside
/// the browser window (docked) or in a window of ours (undocked) and move between them
/// without reloading.
///
/// Why not CefBrowserHost::ShowDevTools: in CEF 158 on macOS it always creates Chromium's
/// own Chrome-style DevTools window, and passing a parent view crashes (CEF's
/// CreateDevToolsBrowser CHECKs Chrome style, and Chrome style is not allowed with a
/// native parent on macOS). So this client plays the part of Chromium's DevTools window:
///  - the frontend (devtools://devtools/bundled/devtools_app.html?can_dock=true) loads in
///    an Alloy-style child browser in the inspected tab's request context (profile);
///  - the renderer helper (UBRendererApp) gives that page window.DevToolsHost and
///    Chromium's devtools_compatibility.js, and forwards every embedder call here;
///  - protocol messages go to the inspected page with SendDevToolsMessage, and replies
///    and events come back through a CefDevToolsMessageObserver;
///  - a docked frontend covers the whole tab area and leaves room for the page; it says
///    where with `setInspectedPageBounds`, and the tab passes that on
///    (`devToolsInspectedPageBounds`), so the page is laid out over it there;
///  - the frontend's settings are kept in the profile's own `devtools.preferences`, as
///    Chromium does. When the frontend's "Dock side" buttons (or its ⇧⌘D) store
///    `currentDockState`, the tab moves DevTools there.
///
/// It is never in the engine's tab registry; UBEngine holds it from the request until
/// OnBeforeClose, so quitting waits for it as well.
class UBDevToolsClient : public CefClient,
                         public CefLifeSpanHandler,
                         public CefRequestHandler,
                         public CefDevToolsMessageObserver {
 public:
  UBDevToolsClient(UBTab* tab, CefRefPtr<CefBrowser> inspected);
  UBDevToolsClient(const UBDevToolsClient&) = delete;
  UBDevToolsClient& operator=(const UBDevToolsClient&) = delete;

  /// Creates the frontend browser as a child of `parent`. Returns false if CEF refused.
  bool Create(NSView* parent, UBDevToolsDock dock);

  CefRefPtr<CefLifeSpanHandler> GetLifeSpanHandler() override { return this; }
  CefRefPtr<CefRequestHandler> GetRequestHandler() override { return this; }
  bool OnProcessMessageReceived(CefRefPtr<CefBrowser> browser,
                                CefRefPtr<CefFrame> frame,
                                CefProcessId source_process,
                                CefRefPtr<CefProcessMessage> message) override;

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
  /// True, and removes the browser's view, which completes the close (as UBTabClient does).
  bool DoClose(CefRefPtr<CefBrowser> browser) override;
  void OnBeforeClose(CefRefPtr<CefBrowser> browser) override;

  // CefRequestHandler: the frontend page never navigates away from DevTools.
  bool OnBeforeBrowse(CefRefPtr<CefBrowser> browser,
                      CefRefPtr<CefFrame> frame,
                      CefRefPtr<CefRequest> request,
                      bool user_gesture,
                      bool is_redirect) override;

  // CefDevToolsMessageObserver (the inspected page's protocol messages)
  bool OnDevToolsMessage(CefRefPtr<CefBrowser> browser,
                         const void* message,
                         size_t message_size) override;

  /// True between OnAfterCreated and OnBeforeClose.
  bool IsOpen() const { return browser_ != nullptr; }
  /// True once OnAfterCreated ran (even if the browser has closed since).
  bool WasCreated() const { return browser_id_ != 0; }
  CefRefPtr<CefBrowser> Browser() const { return browser_; }
  /// Inspects the element at `point` (inspected view coordinates) once the frontend is
  /// ready; the Elements panel shows it.
  void InspectElementAt(const CefPoint& point);
  /// Tells the frontend where it is now (its "Dock side" buttons show this), after the
  /// tab moved it.
  void SetFrontendDock(UBDevToolsDock dock);
  void Focus();
  /// The frontend has loaded and the page has answered it over the protocol. For tests.
  bool IsConnected() const { return frontend_loaded_ && protocol_messages_ > 0; }
  /// Picks `dock` in the frontend the way its own Dock side buttons do. For tests.
  void ChooseDockInFrontend(UBDevToolsDock dock);
  /// Clicks the docked frontend's own close button. For tests.
  void ClickCloseButton();
  /// Gives up the engine registration of a DevTools browser that will never exist (its
  /// tab's browser closed before it was created). Safe to call more than once.
  void Abandon() {
    abandoned_ = true;
    Unregister();
  }
  /// Closes the DevTools browser (without asking), if it is open.
  void Close();
  /// Called by UBEngine just before CefShutdown if this browser never reported closing.
  void ReleaseEngineObjects();

  /// "right", "bottom", "left", "undocked" (DevTools' own names for the dock states).
  static const char* DockName(UBDevToolsDock dock);
  static bool DockFromName(const std::string& name, UBDevToolsDock* dock);

 private:
  void HandleEmbedderMessage(const std::string& json);
  void Ack(int id, CefRefPtr<CefValue> result);
  void CallFrontend(const std::string& function, CefRefPtr<CefListValue> arguments);
  void SetPreference(const std::string& name, const std::string* value);
  CefRefPtr<CefDictionaryValue> Preferences(const char* pref) const;
  void StorePreferences(const char* pref, CefRefPtr<CefDictionaryValue> values);
  void SendOwnProtocolMessage(const std::string& method, CefRefPtr<CefDictionaryValue> params);
  void MaybeInspectPendingPoint();
  void Unregister();

  __weak UBTab* tab_;
  CefRefPtr<CefBrowser> inspected_;
  CefRefPtr<CefBrowser> browser_;
  CefRefPtr<CefRegistration> protocol_registration_;
  int browser_id_ = 0;  // CEF browser ids start at 1; 0 = not created yet
  bool abandoned_ = false;  // its tab gave up on it: close it as soon as it exists
  bool frontend_loaded_ = false;
  bool overlay_ready_ = false;  // the frontend has enabled the Overlay domain
  bool has_pending_inspect_ = false;
  CefPoint pending_inspect_;
  int protocol_messages_ = 0;           // passed on to the frontend
  int own_message_id_ = 0;              // ids of our own protocol calls, see kOwnIdBase
  std::set<std::string> synced_prefs_;  // names the frontend registered as synced
  IMPLEMENT_REFCOUNTING(UBDevToolsClient);
};
