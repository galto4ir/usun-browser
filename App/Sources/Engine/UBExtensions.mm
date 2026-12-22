#import "UBExtensions.h"

#include <algorithm>
#include <map>
#include <string>
#include <vector>

#import "../../Helper/UBExtensionShim.h"
#import "../../Helper/UBRendererIPC.h"
#import "UBEngine+Internal.h"
#import "UBProfileContext+Internal.h"
#import "UBStrings.h"
#import "UBTab+Internal.h"
#include "include/cef_client.h"
#include "include/cef_devtools_message_observer.h"
#include "include/cef_parser.h"

@implementation UBProfileContext (Extensions)

- (NSData*)extensionSettings {
  CefRefPtr<CefValue> value = [self requestContext]->GetPreference("extensions.settings");
  const std::string json = value ? CefWriteJSON(value, JSON_WRITER_DEFAULT).ToString() : "{}";
  return [NSData dataWithBytes:json.data() length:json.size()];
}

@end

#pragma mark - Chrome's window

namespace {

class UBExtensionWindowClient;
/// Open browsers of Chrome's windows, with the client each has.
std::vector<std::pair<CefRefPtr<CefBrowser>, CefRefPtr<UBExtensionWindowClient>>> g_windows;
/// Requested, not created yet.
int g_windows_pending = 0;

bool HostIs(const std::string& host, const std::string& domain) {
  return host == domain || (host.size() > domain.size() &&
                            host.compare(host.size() - domain.size() - 1, std::string::npos, "." + domain) == 0);
}

/// The Web Store, signing in to it, and the browser's own pages stay in Chrome's window.
bool StaysInWindow(const CefString& url) {
  CefURLParts parts;
  if (!CefParseURL(url, parts)) return true;
  const std::string scheme = CefString(&parts.scheme).ToString();
  if (scheme != "http" && scheme != "https") return true;
  const std::string host = CefString(&parts.host).ToString();
  return host == "chromewebstore.google.com" || host == "chrome.google.com" || HostIs(host, "accounts.google.com") ||
         host == "accounts.youtube.com" || host == "consent.google.com";
}

class UBExtensionWindowClient : public CefClient,
                                public CefLifeSpanHandler,
                                public CefDisplayHandler,
                                public CefRequestHandler {
 public:
  explicit UBExtensionWindowClient(void (^open_url)(NSString*)) : open_url_([open_url copy]) {}
  UBExtensionWindowClient(const UBExtensionWindowClient&) = delete;
  UBExtensionWindowClient& operator=(const UBExtensionWindowClient&) = delete;

  CefRefPtr<CefLifeSpanHandler> GetLifeSpanHandler() override { return this; }
  CefRefPtr<CefDisplayHandler> GetDisplayHandler() override { return this; }
  CefRefPtr<CefRequestHandler> GetRequestHandler() override { return this; }

  void OnAfterCreated(CefRefPtr<CefBrowser> browser) override {
    if (!counted_) {
      counted_ = true;
      --g_windows_pending;
      // Chromium ignores CefWindowInfo.bounds here and takes a size of its own.
      dispatch_async(dispatch_get_main_queue(), ^{
        NSWindow* window = ((__bridge NSView*)browser->GetHost()->GetWindowHandle()).window;
        const NSRect screen = (window.screen ?: NSScreen.mainScreen).visibleFrame;
        const CGFloat width = MIN(1100, NSWidth(screen) - 80), height = MIN(820, NSHeight(screen) - 80);
        [window setFrame:NSMakeRect(NSMidX(screen) - width / 2, NSMidY(screen) - height / 2, width, height) display:YES];
      });
    }
    g_windows.emplace_back(browser, this);
    if (UBEngine.isQuitting) CloseSoon(browser);
  }

  void OnBeforeClose(CefRefPtr<CefBrowser> browser) override {
    titles_.erase(browser->GetIdentifier());
    std::erase_if(g_windows, [&](const auto& open) { return open.first->IsSame(browser); });
    [UBEngine extensionWindowDidClose];
  }

  bool OnBeforePopup(CefRefPtr<CefBrowser> browser, CefRefPtr<CefFrame> frame, int popup_id,
                     const CefString& target_url, const CefString& target_frame_name,
                     WindowOpenDisposition target_disposition, bool user_gesture,
                     const CefPopupFeatures& popupFeatures, CefWindowInfo& windowInfo,
                     CefRefPtr<CefClient>& client, CefBrowserSettings& settings,
                     CefRefPtr<CefDictionaryValue>& extra_info, bool* no_javascript_access) override {
    if (StaysInWindow(target_url)) return false;
    if (user_gesture) OpenInUsun(target_url);
    return true;
  }

  bool OnBeforeBrowse(CefRefPtr<CefBrowser> browser, CefRefPtr<CefFrame> frame, CefRefPtr<CefRequest> request,
                      bool user_gesture, bool is_redirect) override {
    if (!frame->IsMain() || StaysInWindow(request->GetURL())) return false;
    OpenInUsun(request->GetURL());
    // A new Chrome tab made only for this page (an extension's welcome page).
    if (!browser->CanGoBack() && !titles_.contains(browser->GetIdentifier())) CloseSoon(browser);
    return true;
  }

  void OnTitleChange(CefRefPtr<CefBrowser> browser, const CefString& title) override {
    titles_[browser->GetIdentifier()] = title.ToString();
  }

  std::string Title(int id) const {
    auto found = titles_.find(id);
    return found == titles_.end() ? std::string() : found->second;
  }

 private:
  static void CloseSoon(CefRefPtr<CefBrowser> browser) {
    dispatch_async(dispatch_get_main_queue(), ^{ browser->GetHost()->CloseBrowser(true); });
  }

  void OpenInUsun(const CefString& url) {
    NSString* target = ToNSString(url);
    void (^open)(NSString*) = open_url_;
    dispatch_async(dispatch_get_main_queue(), ^{ open(target); });
  }

  void (^open_url_)(NSString*);
  bool counted_ = false;
  std::map<int, std::string> titles_;
  IMPLEMENT_REFCOUNTING(UBExtensionWindowClient);
};

}  // namespace

@implementation UBExtensionWindow

+ (void)showURL:(NSString*)url profile:(UBProfileContext*)profile openURL:(void (^)(NSString* url))openURL {
  if (UBEngine.isQuitting) return;
  CefWindowInfo info;
  info.runtime_style = CEF_RUNTIME_STYLE_CHROME;
  CefBrowserSettings settings;
  ++g_windows_pending;
  if (!CefBrowserHost::CreateBrowser(info, new UBExtensionWindowClient(openURL), url.UTF8String, settings, nullptr,
                                     [profile requestContext])) {
    --g_windows_pending;
    NSLog(@"Usun: could not open the extensions window");
  }
}

+ (NSArray<NSString*>*)openTitles {
  NSMutableArray<NSString*>* titles = [NSMutableArray array];
  for (const auto& [browser, client] : g_windows) {
    [titles addObject:ToNSString(CefString(client->Title(browser->GetIdentifier())))];
  }
  return titles;
}

+ (void)closeAll {
  const auto open = g_windows;  // closing changes the list
  for (const auto& entry : open) entry.first->GetHost()->CloseBrowser(true);
}

+ (BOOL)isAnyOpen {
  return g_windows_pending > 0 || !g_windows.empty();
}

+ (void)releaseEngineObjects {
  g_windows.clear();
}

@end

#pragma mark - Popup

@interface UBExtensionPopup ()
- (void)devToolsMessage:(NSDictionary*)message;
@end

namespace {

class UBPopupObserver : public CefDevToolsMessageObserver {
 public:
  explicit UBPopupObserver(UBExtensionPopup* popup) : popup_(popup) {}
  bool OnDevToolsMessage(CefRefPtr<CefBrowser> browser, const void* message, size_t size) override {
    id parsed = [NSJSONSerialization JSONObjectWithData:[NSData dataWithBytes:message length:size] options:0 error:nil];
    if (![parsed isKindOfClass:NSDictionary.class]) return true;
    // Not from inside this callback: the answers send more messages, which Chromium forbids here.
    UBExtensionPopup* popup = popup_;
    dispatch_async(dispatch_get_main_queue(), ^{ [popup devToolsMessage:parsed]; });
    return true;
  }

 private:
  __weak UBExtensionPopup* popup_;
  IMPLEMENT_REFCOUNTING(UBPopupObserver);
};

NSString* JSON(id value) {
  NSData* data = [NSJSONSerialization dataWithJSONObject:value options:NSJSONWritingFragmentsAllowed error:nil];
  return [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
}

/// The Runtime binding through which the service worker opens a tab.
NSString* const kOpenBinding = @"__usunOpenTab";

}  // namespace

@implementation UBExtensionPopup {
  NSString* _popupURL;
  __weak UBTab* _page;
  CefRefPtr<CefRegistration> _registration;
  NSMutableDictionary<NSNumber*, void (^)(NSDictionary* result)>* _replies;
  int _lastMessage;
  int _tabID;
  BOOL _prepared, _loadedPopup, _sizes;
}

- (instancetype)initWithPopupURL:(NSString*)url page:(UBTab*)page profile:(UBProfileContext*)profile {
  // First a page of the extension that runs nothing of its own: from there the tab's id is
  // found and the service worker told, before the popup's scripts ask either.
  NSURLComponents* first = [NSURLComponents componentsWithString:url];
  first.path = @"/manifest.json";
  first.query = nil;
  first.fragment = nil;
  if ((self = [super initWithURL:first.string profile:profile])) {
    _popupURL = [url copy];
    _page = page;
    _replies = [NSMutableDictionary dictionary];
    __weak UBExtensionPopup* weakSelf = self;
    // Whatever goes wrong with the preparations, the popup itself opens.
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 1500 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
      [weakSelf loadPopup];
    });
  }
  return self;
}

- (void)send:(NSString*)method params:(NSDictionary*)params session:(NSString*)session
        then:(void (^)(NSDictionary* result))then {
  CefRefPtr<CefBrowser> browser = [self engineBrowser];
  if (!browser) return;
  // Above the ids CEF gives its own calls on this browser.
  const int number = 1000000 + ++_lastMessage;
  NSMutableDictionary* message = [@{@"id" : @(number), @"method" : method, @"params" : params} mutableCopy];
  if (session) message[@"sessionId"] = session;
  if (then) _replies[@(number)] = then;
  const std::string text = JSON(message).UTF8String;
  browser->GetHost()->SendDevToolsMessage(text.data(), text.size());
}

- (void)mainFrameLoaded {
  if (_prepared) return;
  _prepared = YES;
  CefRefPtr<CefBrowser> browser = [self engineBrowser];
  if (!browser) return;
  _registration = browser->GetHost()->AddDevToolsMessageObserver(new UBPopupObserver(self));
  UBTab* page = _page;
  if (!page || page.extensionTabID != 0) {
    _tabID = page.extensionTabID;
    [self tellServiceWorker];
    return;
  }
  // The first time for this tab: its sound goes off for the moment it takes to find it.
  CefRefPtr<CefBrowser> target = [page engineBrowser];
  const bool wasMuted = target && target->GetHost()->IsAudioMuted();
  if (target) target->GetHost()->SetAudioMuted(true);
  __weak UBExtensionPopup* weakSelf = self;
  [self send:@"Runtime.evaluate"
      params:@{@"expression" : @"globalThis[Symbol.for('usun.find')]?.()", @"awaitPromise" : @YES, @"returnByValue" : @YES}
     session:nil
        then:^(NSDictionary* result) {
          if (target && !wasMuted) target->GetHost()->SetAudioMuted(false);
          UBExtensionPopup* popup = weakSelf;
          if (!popup) return;
          id value = result[@"result"][@"value"];
          popup->_tabID = [value isKindOfClass:NSNumber.class] ? [value intValue] : 0;
          page.extensionTabID = popup->_tabID;
          if (popup->_tabID == 0) NSLog(@"Usun: an extension could not be told which tab is shown");
          [popup tellServiceWorker];
        }];
}

- (NSDictionary*)info {
  UBTab* page = _page;
  return @{@"id" : @(_tabID), @"url" : page.url ?: @"", @"title" : page.title ?: @""};
}

/// Attaches to the extension's service worker, for as long as the popup is open.
- (void)tellServiceWorker {
  __weak UBExtensionPopup* weakSelf = self;
  [self send:@"Target.setAutoAttach"
      params:@{@"autoAttach" : @YES, @"waitForDebuggerOnStart" : @YES, @"flatten" : @YES}
     session:nil
        then:^(NSDictionary*) {
          // A running worker was attached before this answer, and answers in order.
          [weakSelf send:@"Runtime.evaluate" params:@{@"expression" : @"1"} session:nil then:^(NSDictionary*) {
            [weakSelf findPopup];
          }];
        }];
}

/// Extensions can give a tab a popup of its own (chrome.action.setPopup).
- (void)findPopup {
  __weak UBExtensionPopup* weakSelf = self;
  NSString* script = [NSString stringWithFormat:@"chrome.action?.getPopup({tabId: %d}).catch(() => '')", _tabID];
  [self send:@"Runtime.evaluate"
      params:@{@"expression" : script, @"awaitPromise" : @YES, @"returnByValue" : @YES}
     session:nil
        then:^(NSDictionary* result) {
          UBExtensionPopup* popup = weakSelf;
          if (!popup) return;
          NSString* url = result[@"result"][@"value"];
          NSString* own = [popup->_popupURL substringToIndex:[@"chrome-extension://" length] + 33];
          if ([url isKindOfClass:NSString.class] && [url hasPrefix:own]) popup->_popupURL = [url copy];
          [popup loadPopup];
        }];
}

- (void)attachedTo:(NSString*)session type:(NSString*)type {
  if ([type isEqualToString:@"service_worker"]) {
    [self send:@"Runtime.addBinding" params:@{@"name" : kOpenBinding} session:session then:nil];
    NSString* script = [NSString stringWithFormat:@"%s(%@, (url) => globalThis.%@(url)); 0", kExtensionShim, JSON([self info]), kOpenBinding];
    [self send:@"Runtime.evaluate" params:@{@"expression" : script} session:session then:nil];
  }
  [self send:@"Runtime.runIfWaitingForDebugger" params:@{} session:session then:nil];
}

- (void)loadPopup {
  CefRefPtr<CefBrowser> browser = [self engineBrowser];
  if (_loadedPopup || !browser) return;
  _loadedPopup = YES;
  CefRefPtr<CefProcessMessage> message = CefProcessMessage::Create(UB_EXTENSION_INFO_MESSAGE);
  NSDictionary* info = [self info];
  message->GetArgumentList()->SetInt(0, _tabID);
  message->GetArgumentList()->SetString(1, [info[@"url"] UTF8String]);
  message->GetArgumentList()->SetString(2, [info[@"title"] UTF8String]);
  browser->GetMainFrame()->SendProcessMessage(PID_RENDERER, message);
  [self loadURL:_popupURL];
}

- (void)mainFrameURLChanged:(NSString*)url {
  [super mainFrameURLChanged:url];
  // Only now: set before, it is lost with the page the popup replaces.
  CefRefPtr<CefBrowser> browser = [self engineBrowser];
  if (_loadedPopup && !_sizes && browser && ![url hasSuffix:@"/manifest.json"]) {
    _sizes = YES;
    browser->GetHost()->SetAutoResizeEnabled(true, CefSize(25, 25), CefSize(800, 600));
  }
}

- (void)devToolsMessage:(NSDictionary*)message {
  NSNumber* number = message[@"id"];
  if (number) {
    void (^then)(NSDictionary*) = _replies[number];
    [_replies removeObjectForKey:number];
    if (then) then([message[@"result"] isKindOfClass:NSDictionary.class] ? message[@"result"] : @{});
    return;
  }
  NSDictionary* params = message[@"params"];
  if ([message[@"method"] isEqual:@"Target.attachedToTarget"]) {
    [self attachedTo:params[@"sessionId"] type:params[@"targetInfo"][@"type"]];
  } else if ([message[@"method"] isEqual:@"Runtime.bindingCalled"] && [params[@"name"] isEqual:kOpenBinding] &&
             [params[@"payload"] isKindOfClass:NSString.class]) {
    [self extensionPageOpensURL:params[@"payload"]];
  }
}

- (void)contentResized:(NSSize)size {
  if (_sizes && self.onSize) self.onSize(size);
}

- (void)browserClosed {
  _registration = nullptr;
  [super browserClosed];
}

- (void)releaseEngineObjects {
  _registration = nullptr;
  [super releaseEngineObjects];
}

@end
