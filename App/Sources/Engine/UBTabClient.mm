#import "UBTabClient.h"
#import "UBTab+Internal.h"

namespace {
NSString* ToNSString(const CefString& value) {
  return [NSString stringWithUTF8String:value.ToString().c_str()] ?: @"";
}
}  // namespace

void UBTabClient::OnAfterCreated(CefRefPtr<CefBrowser> browser) {
  [tab_ browserCreated:browser];
}

bool UBTabClient::DoClose(CefRefPtr<CefBrowser> browser) {
  // Returning false would make CEF send performClose: to the whole NSWindow.
  // Instead detach this browser's view; that completes the close.
  [tab_ browserWillClose];
  return true;
}

void UBTabClient::OnBeforeClose(CefRefPtr<CefBrowser> browser) {
  [tab_ browserClosed];
}

void UBTabClient::OnAddressChange(CefRefPtr<CefBrowser> browser,
                                  CefRefPtr<CefFrame> frame,
                                  const CefString& url) {
  if (frame->IsMain()) {
    tab_.url = ToNSString(url);
    [tab_ stateChanged];
  }
}

void UBTabClient::OnTitleChange(CefRefPtr<CefBrowser> browser,
                                const CefString& title) {
  tab_.title = ToNSString(title);
  [tab_ stateChanged];
}

void UBTabClient::OnLoadingStateChange(CefRefPtr<CefBrowser> browser,
                                       bool isLoading,
                                       bool canGoBack,
                                       bool canGoForward) {
  tab_.isLoading = isLoading;
  tab_.canGoBack = canGoBack;
  tab_.canGoForward = canGoForward;
  [tab_ stateChanged];
}
