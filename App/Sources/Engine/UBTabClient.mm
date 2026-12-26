#import "UBTabClient.h"
#import "../../Helper/UBRendererIPC.h"
#import "UBDownloads+Internal.h"
#import "UBStrings.h"
#import "UBTab+Internal.h"

#include <algorithm>
#include <set>

#include "include/cef_parser.h"

namespace {
/// The context menu's "Inspect" item (user ids must be in MENU_ID_USER_FIRST…LAST).
constexpr int kCommandInspect = MENU_ID_USER_FIRST;
/// The app's items (UBPageMenuItem), by their index.
constexpr int kCommandAppFirst = MENU_ID_USER_FIRST + 100;
constexpr int kCommandAppLast = MENU_ID_USER_FIRST + 199;

UBMediaKind MediaKind(CefContextMenuParams::MediaType type) {
  switch (type) {
    case CM_MEDIATYPE_IMAGE: return UBMediaKindImage;
    case CM_MEDIATYPE_VIDEO: return UBMediaKindVideo;
    case CM_MEDIATYPE_AUDIO: return UBMediaKindAudio;
    default: return UBMediaKindNone;
  }
}

/// Whether `url` belongs to another app: its scheme is none that Chromium loads itself.
bool IsExternalURL(const CefString& url) {
  static const std::set<std::string> own = {
      "http", "https", "file", "about", "data", "blob", "filesystem", "javascript", "view-source", "ws", "wss",
      "chrome", "chrome-error", "chrome-extension", "chrome-search", "chrome-untrusted", "devtools"};
  std::string text = url.ToString();
  const size_t colon = text.find(':');
  if (colon == std::string::npos || colon == 0) {
    return false;
  }
  text.resize(colon);
  std::transform(text.begin(), text.end(), text.begin(), [](unsigned char c) { return std::tolower(c); });
  return own.count(text) == 0;
}

bool IsWebURL(const std::string& url) {
  return url.rfind("https://", 0) == 0 || url.rfind("http://", 0) == 0;
}

/// The address of the page in `frame`; of the one around it for a frame that is empty (pages
/// open apps through those). "" if there is none.
std::string Requester(CefRefPtr<CefFrame> frame) {
  for (; frame; frame = frame->GetParent()) {
    const std::string url = frame->GetURL().ToString();
    if (IsWebURL(url)) {
      return url;
    }
    if (!url.empty() && url.rfind("about:", 0) != 0) {
      break;
    }
  }
  return std::string();
}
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
                                CefRefPtr<CefFrame> frame,
                                const CefString& target_url,
                                WindowOpenDisposition target_disposition,
                                bool user_gesture) {
  if (user_gesture && IsExternalURL(target_url) && IsOwnBrowser(browser)) {
    RequestExternalURL(target_url, true, Requester(frame));
    return true;
  }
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

void UBTabClient::RequestExternalURL(const CefString& url, bool user_gesture, const std::string& requester) {
  NSString* site = ToNSString(requester);
  NSString* address = ToNSString(url);
  UBTab* tab = tab_;
  // Not from inside CEF's callback: the app shows a question.
  dispatch_async(dispatch_get_main_queue(), ^{
    [tab externalURLRequested:address userGesture:user_gesture requester:site];
  });
}

bool UBTabClient::OnBeforeBrowse(CefRefPtr<CefBrowser> browser,
                                 CefRefPtr<CefFrame> frame,
                                 CefRefPtr<CefRequest> request,
                                 bool user_gesture,
                                 bool is_redirect) {
  // Another app's address, in the page or a frame of it (Zoom uses one): Chromium would
  // show ERR_UNKNOWN_URL_SCHEME. The page stays instead, and the user is asked.
  if (!IsOwnBrowser(browser) || !IsExternalURL(request->GetURL())) {
    return false;
  }
  // After a redirect the frame still shows the page before it, which may have nothing to do
  // with this. And a frame may send the whole page away: the referrer tells.
  std::string requester = is_redirect ? std::string() : Requester(frame);
  const std::string referrer = request->GetReferrerURL().ToString();
  if (!requester.empty() && IsWebURL(referrer)) {
    requester = referrer;
  }
  RequestExternalURL(request->GetURL(), user_gesture, requester);
  return true;
}

void UBTabClient::OnBeforeContextMenu(CefRefPtr<CefBrowser> browser,
                                      CefRefPtr<CefFrame> frame,
                                      CefRefPtr<CefContextMenuParams> params,
                                      CefRefPtr<CefMenuModel> model) {
  if (!IsOwnBrowser(browser)) {
    return;
  }
  const UBMediaKind media = MediaKind(params->GetMediaType());
  NSString* link = ToNSString(params->GetLinkUrl());
  NSString* selection = ToNSString(params->GetSelectionText());
  NSArray<UBPageMenuItem*>* items = [tab_
      menuItemsForTarget:[[UBPageMenuTarget alloc]
                             initWithPageURL:ToNSString(params->GetPageUrl())
                                     linkURL:link
                                    mediaURL:media == UBMediaKindNone ? @"" : ToNSString(params->GetSourceUrl())
                                       media:media
                                   selection:selection]];
  const bool on_page = !params->IsEditable() && selection.length == 0;
  if (on_page && (link.length > 0 || media != UBMediaKindNone)) {
    // On a link or a picture, as in Chrome: its own items, not the page's.
    model->Clear();
  } else if (on_page) {
    const int forward = model->GetIndexOf(MENU_ID_FORWARD);
    if (forward >= 0 && model->GetIndexOf(MENU_ID_RELOAD) < 0) {
      model->InsertItemAt(forward + 1, MENU_ID_RELOAD, "Reload");
    }
    model->SetLabel(MENU_ID_VIEW_SOURCE, "View Page Source");
  }
  // Chromium's own items stay; the app's go above them, or after Copy.
  size_t top = 0;
  for (NSUInteger i = 0; i < items.count && kCommandAppFirst + (int)i <= kCommandAppLast; i++) {
    UBPageMenuItem* item = items[i];
    // "&" marks a shortcut letter in Chromium's menus: "&&" is a plain one.
    const std::string title = [item.title stringByReplacingOccurrencesOfString:@"&" withString:@"&&"].UTF8String;
    if (item.followsCopy) {
      const int copy = model->GetIndexOf(MENU_ID_COPY);
      if (copy >= 0) {
        model->InsertItemAt(copy + 1, kCommandAppFirst + (int)i, title);
      } else {
        model->AddItem(kCommandAppFirst + (int)i, title);
      }
    } else if (item.action) {
      model->InsertItemAt(top++, kCommandAppFirst + (int)i, title);
    } else {
      model->InsertSeparatorAt(top++);
    }
  }
  if (top > 0 && model->GetCount() > top) {
    model->InsertSeparatorAt(top);
  }
  if (!params->IsEditable() && selection.length > 0 && model->GetIndexOf(MENU_ID_PRINT) < 0) {
    model->AddItem(MENU_ID_PRINT, "Print…");
  }
  // Inspect goes last, as in Chrome.
  if (model->GetCount() > 0) {
    model->AddSeparator();
  }
  model->AddItem(kCommandInspect, "Inspect");
}

bool UBTabClient::RunContextMenu(CefRefPtr<CefBrowser> browser,
                                 CefRefPtr<CefFrame> frame,
                                 CefRefPtr<CefContextMenuParams> params,
                                 CefRefPtr<CefMenuModel> model,
                                 CefRefPtr<CefRunContextMenuCallback> callback) {
  void (^reader)(NSArray<NSString*>*) = tab_.menuReader;
  if (!reader || !IsOwnBrowser(browser)) {
    return false;
  }
  tab_.menuReader = nil;
  NSMutableArray<NSString*>* titles = [NSMutableArray array];
  for (size_t i = 0; i < model->GetCount(); i++) {
    [titles addObject:model->GetTypeAt(i) == MENUITEMTYPE_SEPARATOR ? @"-"
                       : [ToNSString(model->GetLabelAt(i)) stringByReplacingOccurrencesOfString:@"&" withString:@""]];
  }
  callback->Cancel();
  dispatch_async(dispatch_get_main_queue(), ^{
    reader(titles);
  });
  return true;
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
  if (command_id >= kCommandAppFirst && command_id <= kCommandAppLast) {
    const NSUInteger index = command_id - kCommandAppFirst;
    dispatch_async(dispatch_get_main_queue(), ^{
      [tab chooseMenuItem:index];
    });
    return true;
  }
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
  RequestNewTab(browser, frame, target_url, target_disposition, user_gesture);
  return true;  // cancel the native popup
}

bool UBTabClient::OnRequestMediaAccessPermission(CefRefPtr<CefBrowser> browser,
                                                 CefRefPtr<CefFrame> frame,
                                                 const CefString& requesting_origin,
                                                 uint32_t requested_permissions,
                                                 CefRefPtr<CefMediaAccessCallback> callback) {
  UBPermissionKind kinds = 0;
  if (requested_permissions & CEF_MEDIA_PERMISSION_DEVICE_AUDIO_CAPTURE) kinds |= UBPermissionKindMicrophone;
  if (requested_permissions & CEF_MEDIA_PERMISSION_DEVICE_VIDEO_CAPTURE) kinds |= UBPermissionKindCamera;
  const uint32_t devices = CEF_MEDIA_PERMISSION_DEVICE_AUDIO_CAPTURE | CEF_MEDIA_PERMISSION_DEVICE_VIDEO_CAPTURE;
  if (!IsOwnBrowser(browser) || kinds == 0 || (requested_permissions & ~devices) != 0) {
    return false;  // sharing the screen: refused, as there is no way yet to choose what to share
  }
  [tab_ requestPermission:[[UBPermissionRequest alloc]
                              initWithKinds:kinds
                                     origin:ToNSString(requesting_origin)
                                   promptID:0
                                     answer:^(UBPermissionAnswer answer) {
                                       if (answer == UBPermissionAnswerAllow) {
                                         callback->Continue(requested_permissions);
                                       } else {
                                         callback->Cancel();
                                       }
                                     }]];
  return true;
}

bool UBTabClient::OnShowPermissionPrompt(CefRefPtr<CefBrowser> browser,
                                         uint64_t prompt_id,
                                         const CefString& requesting_origin,
                                         uint32_t requested_permissions,
                                         CefRefPtr<CefPermissionPromptCallback> callback) {
  const std::pair<uint32_t, UBPermissionKind> known[] = {
      {CEF_PERMISSION_TYPE_NOTIFICATIONS, UBPermissionKindNotifications},
      {CEF_PERMISSION_TYPE_CAMERA_STREAM, UBPermissionKindCamera},
      {CEF_PERMISSION_TYPE_MIC_STREAM, UBPermissionKindMicrophone},
      {CEF_PERMISSION_TYPE_GEOLOCATION, UBPermissionKindLocation},
      {CEF_PERMISSION_TYPE_CLIPBOARD, UBPermissionKindClipboard},
  };
  UBPermissionKind kinds = 0;
  uint32_t rest = requested_permissions;
  for (const auto& [type, kind] : known) {
    if (requested_permissions & type) kinds |= kind;
    rest &= ~type;
  }
  if (!IsOwnBrowser(browser) || kinds == 0 || rest != 0) {
    return false;  // something Usun has no question for: not granted
  }
  [tab_ requestPermission:[[UBPermissionRequest alloc]
                              initWithKinds:kinds
                                     origin:ToNSString(requesting_origin)
                                   promptID:prompt_id
                                     answer:^(UBPermissionAnswer answer) {
                                       callback->Continue(answer == UBPermissionAnswerAllow  ? CEF_PERMISSION_RESULT_ACCEPT
                                                          : answer == UBPermissionAnswerDeny ? CEF_PERMISSION_RESULT_DENY
                                                                                             : CEF_PERMISSION_RESULT_DISMISS);
                                     }]];
  return true;
}

void UBTabClient::OnDismissPermissionPrompt(CefRefPtr<CefBrowser> browser,
                                            uint64_t prompt_id,
                                            cef_permission_request_result_t result) {
  if (IsOwnBrowser(browser)) {
    [tab_ permissionPromptEnded:prompt_id];
  }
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
  if (message->GetName() == UB_EXTENSION_OPEN_MESSAGE) {
    [tab_ extensionPageOpensURL:ToNSString(message->GetArgumentList()->GetString(0))];
    return true;
  }
  if (message->GetName() == UB_NOTIFICATION_MESSAGE) {
    CefRefPtr<CefListValue> list = message->GetArgumentList();
    if (list->GetSize() == 7) {
      [tab_ pageNotification:ToNSString(list->GetString(0))
                         url:ToNSString(list->GetString(1))
                     frameID:ToNSString(frame->GetIdentifier())
                      number:list->GetInt(2)
                       title:ToNSString(list->GetString(3))
                        body:ToNSString(list->GetString(4))
                         tag:ToNSString(list->GetString(5))
                      silent:list->GetBool(6)];
    }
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

void UBTabClient::OnFindResult(CefRefPtr<CefBrowser> browser,
                               int identifier,
                               int count,
                               const CefRect& selectionRect,
                               int activeMatchOrdinal,
                               bool finalUpdate) {
  if (IsOwnBrowser(browser)) {
    [tab_ foundMatch:MAX(activeMatchOrdinal, 0)
                 of:MAX(count, 0)
                 at:NSMakeRect(selectionRect.x, selectionRect.y, selectionRect.width, selectionRect.height)
            isFinal:finalUpdate];
  }
}

bool UBTabClient::OnAutoResize(CefRefPtr<CefBrowser> browser, const CefSize& new_size) {
  if (IsOwnBrowser(browser)) {
    [tab_ contentResized:NSMakeSize(new_size.width, new_size.height)];
  }
  return true;
}

void UBTabClient::OnLoadEnd(CefRefPtr<CefBrowser> browser, CefRefPtr<CefFrame> frame,
                            int httpStatusCode) {
  if (IsOwnBrowser(browser) && frame->IsMain()) {
    [tab_ mainFrameLoaded];
  }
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
      return RequestNewTab(browser, frame, target_url, target_disposition, user_gesture);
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
