#import "UBTabClient.h"
#import "UBStrings.h"
#import "UBTab+Internal.h"

#include "include/cef_parser.h"

namespace {
/// Only web pages (and a blank page) may be opened from a popup request.
bool IsAllowedPopupURL(const CefString& url) {
  if (url == "about:blank") {
    return true;
  }
  CefURLParts parts;
  if (!CefParseURL(url, parts)) {
    return false;
  }
  const std::string scheme = CefString(&parts.scheme).ToString();  // lower case
  return scheme == "http" || scheme == "https";
}
}  // namespace

bool UBTabClient::RequestNewTab(CefRefPtr<CefBrowser> browser,
                                const CefString& target_url,
                                WindowOpenDisposition target_disposition,
                                bool user_gesture) {
  if (!user_gesture || target_url.empty() || !IsAllowedPopupURL(target_url) ||
      !IsOwnBrowser(browser)) {
    return false;
  }
  const BOOL background = target_disposition == CEF_WOD_NEW_BACKGROUND_TAB;
  NSString* url = ToNSString(target_url);
  UBTab* tab = tab_;
  // Not from inside CEF's callback: the new tab creates another browser.
  dispatch_async(dispatch_get_main_queue(), ^{
    [tab popupRequestedWithURL:url background:background];
  });
  return true;
}

bool UBTabClient::OnBeforePopup(CefRefPtr<CefBrowser> browser,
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
  // Never let CEF create a native popup: by default it would share this client, and a
  // second browser here would break the one-browser-per-tab model. A popup the user
  // asked for becomes a request for a new tab; anything else is just blocked.
  RequestNewTab(browser, target_url, target_disposition, user_gesture);
  return true;  // cancel the native popup
}

void UBTabClient::OnAfterCreated(CefRefPtr<CefBrowser> browser) {
  if (browser_id_ != 0) {
    return;  // already serving a browser; ignore any other
  }
  browser_id_ = browser->GetIdentifier();
  [tab_ browserCreated:browser];
}

bool UBTabClient::DoClose(CefRefPtr<CefBrowser> browser) {
  if (!IsOwnBrowser(browser)) {
    return false;  // not ours: CEF's default
  }
  // Returning false would make CEF send performClose: to the whole NSWindow.
  // Instead detach this browser's view on the next run-loop turn (not inside
  // CEF's callback); that completes the close. The block keeps the view alive.
  NSView* view = (__bridge NSView*)browser->GetHost()->GetWindowHandle();
  dispatch_async(dispatch_get_main_queue(), ^{
    [view removeFromSuperview];
  });
  return true;
}

void UBTabClient::OnBeforeClose(CefRefPtr<CefBrowser> browser) {
  if (!IsOwnBrowser(browser)) {
    return;
  }
  [tab_ browserClosed];
}

void UBTabClient::OnAddressChange(CefRefPtr<CefBrowser> browser,
                                  CefRefPtr<CefFrame> frame,
                                  const CefString& url) {
  if (IsOwnBrowser(browser) && frame->IsMain()) {
    [tab_ mainFrameURLChanged:ToNSString(url)];
  }
}

void UBTabClient::OnTitleChange(CefRefPtr<CefBrowser> browser,
                                const CefString& title) {
  if (!IsOwnBrowser(browser)) {
    return;
  }
  tab_.title = ToNSString(title);
  [tab_ stateChanged];
}

void UBTabClient::OnFaviconURLChange(CefRefPtr<CefBrowser> browser,
                                     const std::vector<CefString>& icon_urls) {
  if (!IsOwnBrowser(browser)) {
    return;
  }
  NSMutableArray<NSString*>* urls = [NSMutableArray arrayWithCapacity:icon_urls.size()];
  for (const CefString& url : icon_urls) {
    [urls addObject:ToNSString(url)];
  }
  [tab_ faviconURLsChanged:urls];
}

void UBTabClient::OnLoadingStateChange(CefRefPtr<CefBrowser> browser,
                                       bool isLoading,
                                       bool canGoBack,
                                       bool canGoForward) {
  if (!IsOwnBrowser(browser)) {
    return;
  }
  tab_.isLoading = isLoading;
  tab_.canGoBack = canGoBack;
  tab_.canGoForward = canGoForward;
  [tab_ stateChanged];
}

bool UBTabClient::OnOpenURLFromTab(CefRefPtr<CefBrowser> browser,
                                   CefRefPtr<CefFrame> frame,
                                   const CefString& target_url,
                                   WindowOpenDisposition target_disposition,
                                   bool user_gesture) {
  // ⌘-click and middle-click on a link arrive here, not in OnBeforePopup. Only the
  // "somewhere else" dispositions become new tabs; anything else navigates this tab.
  switch (target_disposition) {
    case CEF_WOD_NEW_FOREGROUND_TAB:
    case CEF_WOD_NEW_BACKGROUND_TAB:
    case CEF_WOD_NEW_WINDOW:
      return RequestNewTab(browser, target_url, target_disposition, user_gesture);
    default:
      return false;
  }
}

void UBTabClient::OnRenderProcessTerminated(CefRefPtr<CefBrowser> browser,
                                            TerminationStatus status,
                                            int error_code,
                                            const CefString& error_string) {
  if (!IsOwnBrowser(browser)) {
    return;
  }
  NSLog(@"Usun: renderer ended (status %d, code %d): %@", (int)status, error_code,
        ToNSString(error_string));
  [tab_ rendererTerminated];
}
