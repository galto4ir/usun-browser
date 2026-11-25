#import "UBDevToolsClient.h"
#import "UBEngine+Internal.h"
#import "UBStrings.h"
#import "UBTab+Internal.h"
#import "UBTabClient.h"

bool UBDevToolsClient::OnBeforePopup(CefRefPtr<CefBrowser> browser,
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
                                     bool* no_javascript_access) {
  // A link the user clicked in DevTools (e.g. a resource's URL) opens as a new tab next
  // to the inspected one, in the same profile; never as a native popup window.
  if (user_gesture && UBIsAllowedPopupURL(target_url)) {
    NSString* url = ToNSString(target_url);
    UBTab* tab = tab_;
    dispatch_async(dispatch_get_main_queue(), ^{
      [tab popupRequestedWithURL:url background:NO];
    });
  }
  return true;  // cancel the native popup
}

void UBDevToolsClient::OnAfterCreated(CefRefPtr<CefBrowser> browser) {
  if (browser_id_ != 0) {
    return;  // already serving a browser; ignore any other
  }
  browser_id_ = browser->GetIdentifier();
  browser_ = browser;
  // Normally still registered; not if its tab closed first and gave up on it. A browser
  // that exists must be waited for on quit either way.
  [UBEngine devToolsDidOpen:this];
  UBTab* tab = tab_;
  if (!tab || tab.isClosed) {
    // Its tab is gone already: this window has nothing to inspect.
    dispatch_async(dispatch_get_main_queue(), ^{
      browser->GetHost()->CloseBrowser(true);
    });
    return;
  }
  [tab devToolsCreated];
}

void UBDevToolsClient::OnBeforeClose(CefRefPtr<CefBrowser> browser) {
  if (browser->GetIdentifier() != browser_id_) {
    return;
  }
  browser_ = nullptr;
  [tab_ devToolsClosed:this];
  Unregister();  // last: this may release the client
}

NSWindow* UBDevToolsClient::Window() const {
  if (!browser_) {
    return nil;
  }
  NSView* view = (__bridge NSView*)browser_->GetHost()->GetWindowHandle();
  return view.window;
}

void UBDevToolsClient::Unregister() {
  [UBEngine devToolsDidClose:this];
}
