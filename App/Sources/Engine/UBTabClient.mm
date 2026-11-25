#import "UBTabClient.h"
#import "UBTab+Internal.h"

#include "include/cef_parser.h"

namespace {
NSString* ToNSString(const CefString& value) {
  return [NSString stringWithUTF8String:value.ToString().c_str()] ?: @"";
}

/// Only web pages (and a blank page) may replace the tab's page from a popup request.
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
  // Never let CEF create a native popup: by default it would share this client,
  // and a second browser here would break the one-browser-per-tab model.
  // A popup the user asked for opens in this tab if it is a web page; plan 2
  // makes it a new tab.
  if (user_gesture && !target_url.empty() && IsAllowedPopupURL(target_url) &&
      IsOwnBrowser(browser)) {
    browser->GetMainFrame()->LoadURL(target_url);
  }
  return true;  // cancel the popup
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
    tab_.url = ToNSString(url);
    [tab_ stateChanged];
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
