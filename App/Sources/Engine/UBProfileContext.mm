#import "UBProfileContext+Internal.h"

#import "UBCookie.h"
#import "UBEngine+Internal.h"
#import "UBStrings.h"

#include <algorithm>
#include <cctype>
#include <string>

#include "UBBlocker.h"
#include "include/cef_cookie.h"
#include "include/cef_parser.h"
#include "include/cef_request_context_handler.h"

namespace {

void OnMain(void (^block)(void)) {
  dispatch_async(dispatch_get_main_queue(), block);
}

/// Runs a block (on the main thread) when CEF reports completion, at most once.
class UBCompletion : public CefCompletionCallback {
 public:
  explicit UBCompletion(void (^block)(void)) : block_(block) {}
  UBCompletion(const UBCompletion&) = delete;
  UBCompletion& operator=(const UBCompletion&) = delete;

  void OnComplete() override {
    void (^block)(void) = block_;
    block_ = nil;
    if (block) OnMain(block);
  }

 private:
  void (^block_)(void);
  IMPLEMENT_REFCOUNTING(UBCompletion);
};

class UBSetCookieCallback : public CefSetCookieCallback {
 public:
  explicit UBSetCookieCallback(void (^block)(BOOL)) : block_(block) {}
  UBSetCookieCallback(const UBSetCookieCallback&) = delete;
  UBSetCookieCallback& operator=(const UBSetCookieCallback&) = delete;

  void OnComplete(bool success) override {
    void (^block)(BOOL) = block_;
    block_ = nil;
    if (block) OnMain(^{ block(success ? YES : NO); });
  }

 private:
  void (^block_)(BOOL);
  IMPLEMENT_REFCOUNTING(UBSetCookieCallback);
};

UBCookieSameSite ToUBSameSite(cef_cookie_same_site_t value) {
  switch (value) {
    case CEF_COOKIE_SAME_SITE_NO_RESTRICTION:
      return UBCookieSameSiteNone;
    case CEF_COOKIE_SAME_SITE_LAX_MODE:
      return UBCookieSameSiteLax;
    case CEF_COOKIE_SAME_SITE_STRICT_MODE:
      return UBCookieSameSiteStrict;
    default:
      return UBCookieSameSiteUnspecified;
  }
}

cef_cookie_same_site_t ToCefSameSite(UBCookieSameSite value) {
  switch (value) {
    case UBCookieSameSiteNone:
      return CEF_COOKIE_SAME_SITE_NO_RESTRICTION;
    case UBCookieSameSiteLax:
      return CEF_COOKIE_SAME_SITE_LAX_MODE;
    case UBCookieSameSiteStrict:
      return CEF_COOKIE_SAME_SITE_STRICT_MODE;
    case UBCookieSameSiteUnspecified:
      break;
  }
  return CEF_COOKIE_SAME_SITE_UNSPECIFIED;
}

UBCookie* ToUBCookie(const CefCookie& cookie) {
  UBCookie* result = [[UBCookie alloc] initWithName:ToNSString(CefString(&cookie.name))
                                              value:ToNSString(CefString(&cookie.value))];
  result.domain = ToNSString(CefString(&cookie.domain));
  result.path = ToNSString(CefString(&cookie.path));
  result.secure = cookie.secure != 0;
  result.httpOnly = cookie.httponly != 0;
  result.sameSite = ToUBSameSite(cookie.same_site);
  if (cookie.has_expires) {
    cef_time_t time;
    double seconds = 0;
    if (cef_time_from_basetime(cookie.expires, &time) && cef_time_to_doublet(&time, &seconds)) {
      result.expires = [NSDate dateWithTimeIntervalSince1970:seconds];
    }
  }
  return result;
}

CefCookie ToCefCookie(UBCookie* cookie) {
  CefCookie result;
  CefString(&result.name) = cookie.name.UTF8String;
  CefString(&result.value) = cookie.value.UTF8String;
  CefString(&result.domain) = cookie.domain.UTF8String;
  CefString(&result.path) = cookie.path.UTF8String;
  result.secure = cookie.secure ? 1 : 0;
  result.httponly = cookie.httpOnly ? 1 : 0;
  result.same_site = ToCefSameSite(cookie.sameSite);
  if (cookie.expires) {
    cef_time_t time;
    cef_basetime_t base;
    if (cef_time_from_doublet(cookie.expires.timeIntervalSince1970, &time) &&
        cef_time_to_basetime(&time, &base)) {
      result.has_expires = 1;
      result.expires = base;
    }
  }
  return result;
}

/// Collects cookies; CEF releases the visitor when visiting is over (also when there
/// were none), and the destructor then hands the list to the main thread.
class UBCookieVisitor : public CefCookieVisitor {
 public:
  explicit UBCookieVisitor(void (^done)(NSArray<UBCookie*>*))
      : done_(done), cookies_([NSMutableArray array]) {}
  UBCookieVisitor(const UBCookieVisitor&) = delete;
  UBCookieVisitor& operator=(const UBCookieVisitor&) = delete;

  ~UBCookieVisitor() override {
    void (^done)(NSArray<UBCookie*>*) = done_;
    NSArray<UBCookie*>* result = [cookies_ copy];
    if (done) OnMain(^{ done(result); });
  }

  bool Visit(const CefCookie& cookie, int count, int total, bool& deleteCookie) override {
    [cookies_ addObject:ToUBCookie(cookie)];
    return true;
  }

 private:
  void (^done_)(NSArray<UBCookie*>*);
  NSMutableArray<UBCookie*>* cookies_;
  IMPLEMENT_REFCOUNTING(UBCookieVisitor);
};

/// Deletes every cookie it visits; tells how many once it is done (it is released then,
/// also when there was none to visit).
class UBCookieDeleter : public CefCookieVisitor {
 public:
  explicit UBCookieDeleter(void (^completion)(NSInteger)) : completion_([completion copy]) {}
  ~UBCookieDeleter() override {
    void (^completion)(NSInteger) = completion_;
    const NSInteger count = count_;
    dispatch_async(dispatch_get_main_queue(), ^{ completion(count); });
  }
  UBCookieDeleter(const UBCookieDeleter&) = delete;
  UBCookieDeleter& operator=(const UBCookieDeleter&) = delete;

  bool Visit(const CefCookie& cookie, int index, int total, bool& delete_cookie) override {
    delete_cookie = true;
    ++count_;
    return true;
  }

 private:
  void (^completion_)(NSInteger);
  NSInteger count_ = 0;
  IMPLEMENT_REFCOUNTING(UBCookieDeleter);
};

/// Cancels ad and tracker requests (UBBlocker) for every browser of the profile, and for
/// its service workers. Runs on the IO thread. Main-frame navigations (and their
/// navigation-preload requests) and downloads are never blocked.
class UBContentBlockingHandler : public CefRequestContextHandler {
 public:
  UBContentBlockingHandler() = default;
  UBContentBlockingHandler(const UBContentBlockingHandler&) = delete;
  UBContentBlockingHandler& operator=(const UBContentBlockingHandler&) = delete;

  CefRefPtr<CefResourceRequestHandler> GetResourceRequestHandler(
      CefRefPtr<CefBrowser> browser,
      CefRefPtr<CefFrame> frame,
      CefRefPtr<CefRequest> request,
      bool is_navigation,
      bool is_download,
      const CefString& request_initiator,
      bool& disable_default_handling) override {
    const cef_resource_type_t resource_type = request->GetResourceType();
    if (is_download || resource_type == RT_MAIN_FRAME ||
        resource_type == RT_NAVIGATION_PRELOAD_MAIN_FRAME) {
      return nullptr;
    }
    CefURLParts parts;
    if (!CefParseURL(request->GetURL(), parts)) {
      return nullptr;
    }
    const std::string scheme = CefString(&parts.scheme).ToString();
    // CEF 158 doesn't call this for WebSocket handshakes (ws, wss): see blocking.html.
    if (scheme != "http" && scheme != "https" && scheme != "ws" && scheme != "wss") {
      return nullptr;
    }
    std::string host = CefString(&parts.host).ToString();
    std::transform(host.begin(), host.end(), host.begin(),
                   [](unsigned char c) { return static_cast<char>(std::tolower(c)); });
    // The top page's site. For the main frame's own requests that is the requesting
    // document's origin: it is current even before the new page's commit reaches the UI
    // thread (where GetMainFrame()->GetURL() would still name the previous page).
    std::string site;
    if (frame && frame->IsMain()) {
      site = request_initiator.ToString();
    } else if (CefRefPtr<CefFrame> top = browser ? browser->GetMainFrame() : nullptr) {
      site = top->GetURL().ToString();
    } else {
      site = request_initiator.ToString();
    }
    const std::string site_key = UBBlocker::SiteKey(site);
    const uint32_t type = UBBlocker::TypeOf(resource_type, scheme);
    if (!UBBlocker::Shared().ShouldBlock(host, site_key, type)) {
      return nullptr;
    }
    disable_default_handling = true;  // no handler: the request is cancelled
    if (browser) {
      const int browser_id = browser->GetIdentifier();
      NSString* key = ToNSString(CefString(site_key));
      OnMain(^{ [UBEngine requestBlockedForBrowserID:browser_id siteKey:key]; });
    }
    return nullptr;
  }

 private:
  IMPLEMENT_REFCOUNTING(UBContentBlockingHandler);
};

}  // namespace

@implementation UBProfileContext {
  CefRefPtr<CefRequestContext> _requestContext;
}

- (nullable instancetype)initWithCachePath:(NSString*)cachePath {
  if (!(self = [super init])) {
    return nil;
  }
  _cachePath = [cachePath copy];
  [[NSFileManager defaultManager] createDirectoryAtPath:cachePath
                            withIntermediateDirectories:YES
                                             attributes:nil
                                                  error:nil];
  CefRequestContextSettings settings;
  CefString(&settings.cache_path) = cachePath.UTF8String;
  settings.persist_session_cookies = true;
  _requestContext = CefRequestContext::CreateContext(settings, new UBContentBlockingHandler());
  if (!_requestContext) {
    return nil;
  }
  return self;
}

- (nullable instancetype)initInMemory {
  if (!(self = [super init])) {
    return nil;
  }
  _cachePath = @"";
  CefRequestContextSettings settings;  // no cache_path: nothing is stored on disk
  _requestContext = CefRequestContext::CreateContext(settings, new UBContentBlockingHandler());
  if (!_requestContext) {
    return nil;
  }
  return self;
}

- (CefRefPtr<CefRequestContext>)requestContext {
  return _requestContext;
}

/// Runs `body` on the main thread with the profile's cookie manager once its storage is
/// ready (or with nullptr if there is none). Called at most once.
- (void)withCookieManager:(void (^)(CefRefPtr<CefCookieManager> manager))body {
  __block BOOL called = NO;
  __block CefRefPtr<CefCookieManager> manager;
  void (^once)(void) = ^{
    if (called) return;
    called = YES;
    body(manager);
  };
  manager = _requestContext->GetCookieManager(new UBCompletion(once));
  if (!manager) {
    once();
  }
}

- (void)setCookie:(UBCookie*)cookie
           forURL:(NSString*)url
       completion:(void (^)(BOOL success))completion {
  const CefCookie cefCookie = ToCefCookie(cookie);
  NSString* target = [url copy];
  [self withCookieManager:^(CefRefPtr<CefCookieManager> manager) {
    if (!manager ||
        !manager->SetCookie(target.UTF8String, cefCookie, new UBSetCookieCallback(completion))) {
      completion(NO);
    }
  }];
}

- (void)cookiesForURL:(NSString*)url
           completion:(void (^)(NSArray<UBCookie*>* cookies))completion {
  NSString* target = [url copy];
  [self withCookieManager:^(CefRefPtr<CefCookieManager> manager) {
    if (!manager) {
      completion(@[]);
      return;
    }
    CefRefPtr<UBCookieVisitor> visitor = new UBCookieVisitor(completion);
    manager->VisitUrlCookies(target.UTF8String, true, visitor);
  }];
}

- (void)deleteCookiesForURL:(NSString*)url completion:(void (^)(NSInteger count))completion {
  NSString* target = [url copy];
  [self withCookieManager:^(CefRefPtr<CefCookieManager> manager) {
    if (!manager) {
      completion(0);
      return;
    }
    // Refused or not, releasing the visitor completes.
    CefRefPtr<UBCookieDeleter> visitor = new UBCookieDeleter(completion);
    manager->VisitUrlCookies(target.UTF8String, true, visitor);
  }];
}

- (void)setPermission:(UBPermissionKind)kind origin:(NSString*)origin allowed:(NSNumber*)allowed {
  cef_content_setting_types_t type;
  switch (kind) {
    case UBPermissionKindNotifications: type = CEF_CONTENT_SETTING_TYPE_NOTIFICATIONS; break;
    case UBPermissionKindCamera: type = CEF_CONTENT_SETTING_TYPE_MEDIASTREAM_CAMERA; break;
    case UBPermissionKindMicrophone: type = CEF_CONTENT_SETTING_TYPE_MEDIASTREAM_MIC; break;
    case UBPermissionKindLocation: type = CEF_CONTENT_SETTING_TYPE_GEOLOCATION; break;
    case UBPermissionKindClipboard: type = CEF_CONTENT_SETTING_TYPE_CLIPBOARD_READ_WRITE; break;
    default: return;
  }
  const CefString site(origin.UTF8String);
  _requestContext->SetContentSetting(site, site, type,
                                     !allowed            ? CEF_CONTENT_SETTING_VALUE_DEFAULT
                                     : allowed.boolValue ? CEF_CONTENT_SETTING_VALUE_ALLOW
                                                         : CEF_CONTENT_SETTING_VALUE_BLOCK);
}

- (void)flushCookiesWithCompletion:(void (^)(void))completion {
  [self withCookieManager:^(CefRefPtr<CefCookieManager> manager) {
    if (!manager || !manager->FlushStore(new UBCompletion(completion))) {
      completion();
    }
  }];
}

@end
