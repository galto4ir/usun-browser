#pragma once

#include "include/cef_client.h"

@class UBTab;

/// Receives CEF callbacks for one UBTab and forwards them to it.
/// It serves exactly one browser: the first one created with it. Callbacks for any
/// other browser are ignored (popups are cancelled, so there should never be one).
class UBTabClient : public CefClient,
                    public CefLifeSpanHandler,
                    public CefLoadHandler,
                    public CefDisplayHandler {
 public:
  explicit UBTabClient(UBTab* tab) : tab_(tab) {}
  UBTabClient(const UBTabClient&) = delete;
  UBTabClient& operator=(const UBTabClient&) = delete;

  CefRefPtr<CefLifeSpanHandler> GetLifeSpanHandler() override { return this; }
  CefRefPtr<CefLoadHandler> GetLoadHandler() override { return this; }
  CefRefPtr<CefDisplayHandler> GetDisplayHandler() override { return this; }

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
  bool DoClose(CefRefPtr<CefBrowser> browser) override;
  void OnBeforeClose(CefRefPtr<CefBrowser> browser) override;

  // CefDisplayHandler
  void OnAddressChange(CefRefPtr<CefBrowser> browser,
                       CefRefPtr<CefFrame> frame,
                       const CefString& url) override;
  void OnTitleChange(CefRefPtr<CefBrowser> browser,
                     const CefString& title) override;

  // CefLoadHandler
  void OnLoadingStateChange(CefRefPtr<CefBrowser> browser,
                            bool isLoading,
                            bool canGoBack,
                            bool canGoForward) override;

 private:
  /// True only for the browser recorded in OnAfterCreated.
  bool IsOwnBrowser(CefRefPtr<CefBrowser> browser) const {
    return browser_id_ != 0 && browser->GetIdentifier() == browser_id_;
  }

  __weak UBTab* tab_;
  int browser_id_ = 0;  // CEF browser ids start at 1; 0 = not created yet
  IMPLEMENT_REFCOUNTING(UBTabClient);
};
