#import "UBExtensions.h"

#include <algorithm>
#include <map>
#include <set>
#include <string>
#include <vector>

#import "../../Helper/UBExtensionShim.h"
#import "../../Helper/UBRendererIPC.h"
#import "UBEngine+Internal.h"
#import "UBProfileContext+Internal.h"
#import "UBStrings.h"
#import "UBTab+Internal.h"
#include "include/views/cef_browser_view.h"
#include "include/views/cef_window.h"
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

/// Browsers of windows Chrome opened by itself.
std::vector<CefRefPtr<CefBrowser>> g_strays;
void (^g_on_stray_page)(NSString* url, NSString* cachePath);

/// Pages Usun shows in its tabs: websites, and pages of extensions.
bool IsTabPage(const CefString& url, bool extensions) {
  const std::string address = url.ToString();
  return address.starts_with("https://") || address.starts_with("http://") ||
         (extensions && address.starts_with("chrome-extension://"));
}

void CloseSoon(CefRefPtr<CefBrowser> browser) {
  dispatch_async(dispatch_get_main_queue(), ^{ browser->GetHost()->CloseBrowser(true); });
}

/// Takes Chrome's windows off the screen as soon as they are put there, for as long as there
/// are any. The browser is reported before its window exists, and Chrome fades it in, so
/// this looks at every stage of the run loop.
void KeepStraysHidden() {
  static CFRunLoopObserverRef observer = nullptr;
  if (observer) return;
  observer = CFRunLoopObserverCreateWithHandler(nullptr, kCFRunLoopAllActivities, true, 0, ^(CFRunLoopObserverRef, CFRunLoopActivity) {
    if (g_strays.empty()) {
      CFRunLoopRemoveObserver(CFRunLoopGetMain(), observer, kCFRunLoopCommonModes);
      CFRelease(observer);
      observer = nullptr;
      return;
    }
    for (NSWindow* window in NSApp.windows) {
      if (window.visible && [window.className isEqualToString:@"BrowserNativeWidgetWindow"]) {
        window.alphaValue = 0;
        [window orderOut:nil];
      }
    }
  });
  CFRunLoopAddObserver(CFRunLoopGetMain(), observer, kCFRunLoopCommonModes);
}

/// Extensions open pages (a welcome page after installing) with chrome.tabs.create. Without a
/// Chrome window Chromium makes one: it stays invisible, its pages open as Usun tabs, and it
/// closes. Without this client such a window would also keep the app from quitting.
class UBStrayWindowClient : public CefClient,
                            public CefLifeSpanHandler,
                            public CefDisplayHandler,
                            public CefRequestHandler {
 public:
  UBStrayWindowClient() = default;
  UBStrayWindowClient(const UBStrayWindowClient&) = delete;
  UBStrayWindowClient& operator=(const UBStrayWindowClient&) = delete;

  CefRefPtr<CefLifeSpanHandler> GetLifeSpanHandler() override { return this; }
  CefRefPtr<CefDisplayHandler> GetDisplayHandler() override { return this; }
  CefRefPtr<CefRequestHandler> GetRequestHandler() override { return this; }

  void OnAfterCreated(CefRefPtr<CefBrowser> browser) override {
    g_strays.push_back(browser);
    KeepStraysHidden();
    // The empty new tab Chrome puts first, or a page that never came. An extension's page
    // needs that window to open in, so it stays a moment.
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 3000 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
      for (const auto& open : g_strays) {
        if (!open->IsSame(browser)) continue;
        browser->GetHost()->CloseBrowser(true);
        return;
      }
    });
  }

  void OnBeforeClose(CefRefPtr<CefBrowser> browser) override {
    moved_.erase(browser->GetIdentifier());
    std::erase_if(g_strays, [&](const auto& open) { return open->IsSame(browser); });
    [UBEngine extensionWindowDidClose];
  }

  bool OnBeforeBrowse(CefRefPtr<CefBrowser> browser, CefRefPtr<CefFrame> frame, CefRefPtr<CefRequest> request,
                      bool user_gesture, bool is_redirect) override {
    return frame->IsMain() && Move(browser, request->GetURL());
  }

  void OnAddressChange(CefRefPtr<CefBrowser> browser, CefRefPtr<CefFrame> frame, const CefString& url) override {
    if (frame->IsMain()) Move(browser, url);
  }

 private:
  bool Move(CefRefPtr<CefBrowser> browser, const CefString& url) {
    if (!IsTabPage(url, true)) return false;
    if (!moved_.insert(browser->GetIdentifier()).second) return true;
    NSString* page = ToNSString(url);
    NSString* path = ToNSString(browser->GetHost()->GetRequestContext()->GetCachePath());
    dispatch_async(dispatch_get_main_queue(), ^{
      if (g_on_stray_page && !UBEngine.isQuitting) g_on_stray_page(page, path);
    });
    CloseSoon(browser);
    return true;
  }

  std::set<int> moved_;
  IMPLEMENT_REFCOUNTING(UBStrayWindowClient);
};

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
    if (!IsTabPage(target_url, true)) return false;
    if (user_gesture) OpenInUsun(target_url);
    return true;
  }

  bool OnBeforeBrowse(CefRefPtr<CefBrowser> browser, CefRefPtr<CefFrame> frame, CefRefPtr<CefRequest> request,
                      bool user_gesture, bool is_redirect) override {
    if (!frame->IsMain() || !IsTabPage(request->GetURL(), false)) return false;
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

/// The window around it: only a title bar, none of Chrome's tabs or address bar.
class UBExtensionWindowDelegate : public CefWindowDelegate {
 public:
  explicit UBExtensionWindowDelegate(CefRefPtr<CefBrowserView> view) : view_(view) {}
  UBExtensionWindowDelegate(const UBExtensionWindowDelegate&) = delete;
  UBExtensionWindowDelegate& operator=(const UBExtensionWindowDelegate&) = delete;

  void OnWindowCreated(CefRefPtr<CefWindow> window) override {
    window->SetTitle("Extensions");
    window->AddChildView(view_);
    window->CenterWindow(CefSize(1000, 760));
    window->Show();
    view_->RequestFocus();
  }
  void OnWindowDestroyed(CefRefPtr<CefWindow> window) override { view_ = nullptr; }
  bool CanClose(CefRefPtr<CefWindow> window) override {
    CefRefPtr<CefBrowser> browser = view_ ? view_->GetBrowser() : nullptr;
    return !browser || browser->GetHost()->TryCloseBrowser();
  }
  CefRect GetInitialBounds(CefRefPtr<CefWindow> window) override { return CefRect(0, 0, 1000, 760); }
  CefSize GetMinimumSize(CefRefPtr<CefView> view) override { return CefSize(480, 360); }
  cef_runtime_style_t GetWindowRuntimeStyle() override { return CEF_RUNTIME_STYLE_CHROME; }

 private:
  CefRefPtr<CefBrowserView> view_;
  IMPLEMENT_REFCOUNTING(UBExtensionWindowDelegate);
};

class UBExtensionViewDelegate : public CefBrowserViewDelegate {
 public:
  UBExtensionViewDelegate() = default;
  UBExtensionViewDelegate(const UBExtensionViewDelegate&) = delete;
  UBExtensionViewDelegate& operator=(const UBExtensionViewDelegate&) = delete;
  ChromeToolbarType GetChromeToolbarType(CefRefPtr<CefBrowserView> view) override { return CEF_CTT_NONE; }
  cef_runtime_style_t GetBrowserRuntimeStyle() override { return CEF_RUNTIME_STYLE_CHROME; }

 private:
  IMPLEMENT_REFCOUNTING(UBExtensionViewDelegate);
};

}  // namespace

CefRefPtr<CefClient> UBNewStrayWindowClient() { return new UBStrayWindowClient(); }

@implementation UBExtensionWindow

+ (void)showURL:(NSString*)url profile:(UBProfileContext*)profile openURL:(void (^)(NSString* url))openURL {
  if (UBEngine.isQuitting) return;
  CefBrowserSettings settings;
  ++g_windows_pending;
  CefRefPtr<CefBrowserView> view =
      CefBrowserView::CreateBrowserView(new UBExtensionWindowClient(openURL), url.UTF8String, settings, nullptr,
                                        [profile requestContext], new UBExtensionViewDelegate());
  if (!view) {
    --g_windows_pending;
    NSLog(@"Usun: could not open the extensions window");
    return;
  }
  CefWindow::CreateTopLevelWindow(new UBExtensionWindowDelegate(view));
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
  const auto strays = g_strays;
  for (const auto& browser : strays) browser->GetHost()->CloseBrowser(true);
}

+ (BOOL)isAnyOpen {
  return g_windows_pending > 0 || !g_windows.empty() || !g_strays.empty();
}

+ (void)releaseEngineObjects {
  g_windows.clear();
  g_strays.clear();
}

+ (void)smokeOpenStray:(NSString*)url profile:(UBProfileContext*)profile {
  CefWindowInfo info;
  info.runtime_style = CEF_RUNTIME_STYLE_CHROME;
  CefBrowserHost::CreateBrowser(info, new UBStrayWindowClient(), url.UTF8String, CefBrowserSettings(), nullptr,
                                [profile requestContext]);
}

+ (void (^)(NSString*, NSString*))onStrayPage {
  return g_on_stray_page;
}

+ (void)setOnStrayPage:(void (^)(NSString*, NSString*))onStrayPage {
  g_on_stray_page = [onStrayPage copy];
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
