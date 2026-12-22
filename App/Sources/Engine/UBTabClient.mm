#import "UBTabClient.h"
#import "../../Helper/UBRendererIPC.h"
#import "UBDownloads+Internal.h"
#import "UBStrings.h"
#import "UBTab+Internal.h"

#include "include/cef_parser.h"

namespace {
/// The context menu's "Inspect" item (user ids must be in MENU_ID_USER_FIRST…LAST).
constexpr int kCommandInspect = MENU_ID_USER_FIRST;
}  // namespace

bool UBIsAllowedPopupURL(const CefString& url) {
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

CefRefPtr<CefDownloadHandler> UBTabClient::GetDownloadHandler() {
  return UBSharedDownloadHandler();
}

bool UBTabClient::RequestNewTab(CefRefPtr<CefBrowser> browser,
                                const CefString& target_url,
                                WindowOpenDisposition target_disposition,
                                bool user_gesture) {
  if (!user_gesture || target_url.empty() || !UBIsAllowedPopupURL(target_url) ||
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

void UBTabClient::OnBeforeContextMenu(CefRefPtr<CefBrowser> browser,
                                      CefRefPtr<CefFrame> frame,
                                      CefRefPtr<CefContextMenuParams> params,
                                      CefRefPtr<CefMenuModel> model) {
  if (!IsOwnBrowser(browser)) {
    return;
  }
  // Keep Chromium's own items; Inspect goes last, as in Chrome.
  if (model->GetCount() > 0) {
    model->AddSeparator();
  }
  model->AddItem(kCommandInspect, "Inspect");
}

bool UBTabClient::OnContextMenuCommand(CefRefPtr<CefBrowser> browser,
                                       CefRefPtr<CefFrame> frame,
                                       CefRefPtr<CefContextMenuParams> params,
                                       int command_id,
                                       EventFlags event_flags) {
  if (!IsOwnBrowser(browser)) {
    return false;
  }
  UBTab* tab = tab_;
  switch (command_id) {
    case kCommandInspect: {
      // The click point, in the browser view's coordinates (what DOM.getNodeForLocation expects).
      const NSPoint point = NSMakePoint(params->GetXCoord(), params->GetYCoord());
      dispatch_async(dispatch_get_main_queue(), ^{
        [tab inspectElementAtPoint:point];
      });
      return true;
    }
    case MENU_ID_VIEW_SOURCE: {
      // Chromium's own View Source opens a popup, which the popup rule cancels: open
      // it as a new tab instead, the same way as View > Developer > View Source.
      dispatch_async(dispatch_get_main_queue(), ^{
        [tab viewSourceRequested];
      });
      return true;
    }
    default:
      return false;
  }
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

bool UBTabClient::OnProcessMessageReceived(CefRefPtr<CefBrowser> browser,
                                           CefRefPtr<CefFrame> frame,
                                           CefProcessId source_process,
                                           CefRefPtr<CefProcessMessage> message) {
  if (source_process != PID_RENDERER || !IsOwnBrowser(browser) || !frame) {
    return false;
  }
  if (message->GetName() == UB_MEDIA_PLAYING_MESSAGE) {
    [tab_ framePlaysMedia];
    return true;
  }
  if (message->GetName() == UB_LOGIN_EVENT_MESSAGE) {
    CefRefPtr<CefListValue> list = message->GetArgumentList();
    if (list->GetSize() == 9) {
      [tab_ loginEvent:ToNSString(list->GetString(0))
                   url:ToNSString(list->GetString(1))
               frameID:ToNSString(frame->GetIdentifier())
             mainFrame:frame->IsMain()
              username:ToNSString(list->GetString(2))
              password:ToNSString(list->GetString(3))
                  rect:NSMakeRect(list->GetDouble(4), list->GetDouble(5), list->GetDouble(6), list->GetDouble(7))
            pixelRatio:list->GetDouble(8)];
    }
    return true;
  }
  if (message->GetName() == UB_PIP_BACK_TO_TAB_MESSAGE) {
    [tab_ pictureInPictureWantsTab];
    return true;
  }
  if (message->GetName() == UB_PIP_CHANGED_MESSAGE) {
    CefRefPtr<CefListValue> arguments = message->GetArgumentList();
    if (arguments->GetSize() == 1 && arguments->GetType(0) == VTYPE_BOOL) {
      NSString* frameID = [NSString stringWithUTF8String:frame->GetIdentifier().ToString().c_str()];
      [tab_ frame:frameID pictureInPictureChanged:arguments->GetBool(0)];
    }
    return true;
  }
  if (!frame->IsMain() || message->GetName() != UB_RENDERER_PID_MESSAGE) {
    return false;
  }
  CefRefPtr<CefListValue> arguments = message->GetArgumentList();
  if (arguments->GetSize() == 1 && arguments->GetType(0) == VTYPE_INT && arguments->GetInt(0) > 0) {
    [tab_ rendererProcessChanged:arguments->GetInt(0)];
  }
  return true;
}

// A blank tab, or the empty about:blank#history under the History page, takes no keyboard
// when it loads: the search field Usun draws over it has it (a click or focusPage still
// focuses it).
bool UBTabClient::OnSetFocus(CefRefPtr<CefBrowser> browser, FocusSource source) {
  if (source != FOCUS_SOURCE_NAVIGATION) {
    return false;
  }
  CefRefPtr<CefFrame> frame = browser->GetMainFrame();
  const std::string url = frame ? frame->GetURL().ToString() : std::string();
  return url.empty() || url.rfind("about:blank", 0) == 0;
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
  // A new load begins: forget the last one's result. (Not in OnLoadStart: Chromium's
  // error page starts loading after OnLoadError and would clear the error.)
  if (isLoading && !tab_.isLoading) {
    tab_.mainFrameStatus = 0;
  }
  tab_.isLoading = isLoading;
  tab_.canGoBack = canGoBack;
  tab_.canGoForward = canGoForward;
  [tab_ stateChanged];
}

void UBTabClient::OnLoadEnd(CefRefPtr<CefBrowser> browser, CefRefPtr<CefFrame> frame,
                            int httpStatusCode) {
  if (!IsOwnBrowser(browser) || !frame->IsMain()) {
    return;
  }
  // A failed load also ends here (status 0): keep the error OnLoadError set.
  if (httpStatusCode > 0) {
    tab_.mainFrameStatus = httpStatusCode;
  }
  [tab_ stateChanged];
}

void UBTabClient::OnLoadError(CefRefPtr<CefBrowser> browser, CefRefPtr<CefFrame> frame,
                              ErrorCode errorCode, const CefString&, const CefString&) {
  // ERR_ABORTED: the user or a new navigation stopped it, not a failure.
  if (!IsOwnBrowser(browser) || !frame->IsMain() || errorCode == ERR_ABORTED) {
    return;
  }
  tab_.mainFrameStatus = errorCode;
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

// No Chrome-style dialog: the tab is marked and the Task Manager (or its banner) offers
// to end it; meanwhile Chromium keeps waiting.
bool UBTabClient::OnRenderProcessUnresponsive(CefRefPtr<CefBrowser> browser,
                                              CefRefPtr<CefUnresponsiveProcessCallback> callback) {
  if (!IsOwnBrowser(browser)) {
    return false;
  }
  NSLog(@"Usun: renderer not responding");
  [tab_ rendererBecameUnresponsive:callback];
  return true;
}

void UBTabClient::OnRenderProcessResponsive(CefRefPtr<CefBrowser> browser) {
  if (IsOwnBrowser(browser)) {
    [tab_ rendererBecameResponsive];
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
  [tab_ rendererTerminatedWithStatus:(int)status code:error_code];
}
