#import "UBTab+Internal.h"
#import "UBDownloads+Internal.h"
#import "UBDevToolsClient.h"
#import "UBEngine+Internal.h"
#import "UBProfileContext+Internal.h"
#import "UBStrings.h"
#import "UBTabClient.h"
#import "../../Helper/UBLoginOrigin.h"
#import "../../Helper/UBRendererIPC.h"

#import <ImageIO/ImageIO.h>

#include <cmath>
#include <signal.h>
#include "UBBlocker.h"
#include "include/cef_devtools_message_observer.h"
#include "include/cef_image.h"
#include "include/cef_values.h"

namespace {

cef_zoom_command_t ToCefZoomCommand(UBZoomCommand command) {
  switch (command) {
    case UBZoomCommandZoomOut:
      return CEF_ZOOM_COMMAND_OUT;
    case UBZoomCommandResetZoom:
      return CEF_ZOOM_COMMAND_RESET;
    case UBZoomCommandZoomIn:
      return CEF_ZOOM_COMMAND_IN;
  }
  return CEF_ZOOM_COMMAND_RESET;
}

/// Favicons are fetched only from the web or inline data, never from local files.
BOOL IsFetchableIconURL(NSString* url) {
  NSString* scheme = [NSURL URLWithString:url].scheme.lowercaseString;
  return [scheme isEqualToString:@"http"] || [scheme isEqualToString:@"https"] ||
         [scheme isEqualToString:@"data"];
}

/// Puts one downloaded picture on the clipboard.
class UBCopyImageCallback : public CefDownloadImageCallback {
 public:
  UBCopyImageCallback() = default;
  UBCopyImageCallback(const UBCopyImageCallback&) = delete;
  UBCopyImageCallback& operator=(const UBCopyImageCallback&) = delete;

  void OnDownloadImageFinished(const CefString& image_url,
                               int http_status_code,
                               CefRefPtr<CefImage> image) override {
    int width = 0;
    int height = 0;
    CefRefPtr<CefBinaryValue> png =
        image && !image->IsEmpty() ? image->GetAsPNG(1.0f, true, width, height) : nullptr;
    if (!png || png->GetSize() == 0) {
      NSBeep();  // the clipboard keeps what it had
      return;
    }
    NSMutableData* data = [NSMutableData dataWithLength:png->GetSize()];
    png->GetData(data.mutableBytes, data.length, 0);
    NSPasteboard* pasteboard = NSPasteboard.generalPasteboard;
    [pasteboard clearContents];
    [pasteboard setData:data forType:NSPasteboardTypePNG];
  }

 private:
  IMPLEMENT_REFCOUNTING(UBCopyImageCallback);
};

/// Receives one favicon download (on the UI thread) and hands the image to the tab.
class UBFaviconCallback : public CefDownloadImageCallback {
 public:
  explicit UBFaviconCallback(UBTab* tab) : tab_(tab) {}
  UBFaviconCallback(const UBFaviconCallback&) = delete;
  UBFaviconCallback& operator=(const UBFaviconCallback&) = delete;

  void OnDownloadImageFinished(const CefString& image_url,
                               int http_status_code,
                               CefRefPtr<CefImage> image) override {
    if (!image || image->IsEmpty()) {
      return;
    }
    int width = 0;
    int height = 0;
    CefRefPtr<CefBinaryValue> png = image->GetAsPNG(2.0f, true, width, height);
    if (!png) {
      png = image->GetAsPNG(1.0f, true, width, height);
    }
    if (!png || png->GetSize() == 0) {
      return;
    }
    NSMutableData* data = [NSMutableData dataWithLength:png->GetSize()];
    png->GetData(data.mutableBytes, data.length, 0);
    NSImage* icon = [[NSImage alloc] initWithData:data];
    if (icon) {
      [tab_ faviconLoaded:icon forURL:ToNSString(image_url)];
    }
  }

 private:
  __weak UBTab* tab_;
  IMPLEMENT_REFCOUNTING(UBFaviconCallback);
};

/// Hands the replies to UBTab's own protocol calls (ids from kTabMessageIDBase) to the tab.
class UBTabProtocolObserver : public CefDevToolsMessageObserver {
 public:
  explicit UBTabProtocolObserver(UBTab* tab) : tab_(tab) {}

  bool OnDevToolsMessage(CefRefPtr<CefBrowser> browser, const void* message, size_t size) override {
    static constexpr char kPrefix[] = "{\"id\":";
    constexpr size_t prefix = sizeof(kPrefix) - 1;
    const char* text = static_cast<const char*>(message);
    if (size <= prefix || strncmp(text, kPrefix, prefix) != 0) return false;
    const int number = (int)strtol(text + prefix, nullptr, 10);
    if (number < kTabMessageIDBase) return false;
    // Not from inside this callback: the answer may send the next call.
    Post([NSData dataWithBytes:message length:size], number);
    return true;
  }

  void OnDevToolsAgentDetached(CefRefPtr<CefBrowser> browser) override { Post(nil, 0); }

 private:
  void Post(NSData* message, int number) {
    __weak UBTab* tab = tab_;
    dispatch_async(dispatch_get_main_queue(), ^{ [tab protocolReply:message number:number]; });
  }

  __weak UBTab* tab_;
  IMPLEMENT_REFCOUNTING(UBTabProtocolObserver);
};

/// Automatic picture-in-picture (see enterPictureInPicture), in the main frame.
constexpr char kEnterPictureInPictureScript[] =
    "(() => {"
    "  if (!document.pictureInPictureEnabled || document.pictureInPictureElement) return 'busy';"
    "  const area = (v) => v.clientWidth * v.clientHeight;"
    "  const best = [...document.querySelectorAll('video')]"
    "    .filter((v) => !v.paused && !v.ended && !v.muted && v.volume > 0 && v.readyState >= 2"
    "                   && !v.disablePictureInPicture && v.clientWidth >= 200 && v.clientHeight >= 120)"
    "    .sort((a, b) => area(b) - area(a))[0];"
    "  if (!best) return 'none';"
    "  return best.requestPictureInPicture().then(() => 'entered', (e) => 'failed: ' + e.name);"
    "})()";

/// Run in every frame (no user gesture needed to leave picture-in-picture).
constexpr char kExitPictureInPictureScript[] =
    "document.pictureInPictureElement && document.exitPictureInPicture().catch(() => {});";
constexpr char kClosePictureInPictureScript[] =
    "if (document.pictureInPictureElement) {"
    "  document.pictureInPictureElement.pause();"
    "  document.exitPictureInPicture().catch(() => {});"
    "}";

}  // namespace

@interface UBTab () <NSWindowDelegate>
@end

@interface UBLoginEvent ()
@property(nonatomic, readwrite) UBLoginEventKind kind;
@property(nonatomic, readwrite, copy) NSString* url;
@property(nonatomic, readwrite, copy) NSString* frameID;
@property(nonatomic, readwrite) BOOL isMainFrame;
@property(nonatomic, readwrite, copy) NSString* username;
@property(nonatomic, readwrite, copy) NSString* password;
@property(nonatomic, readwrite) NSRect fieldRect;
@property(nonatomic, readwrite) BOOL showsPassword;
@end

@implementation UBLoginEvent
@end

@implementation UBPermissionRequest {
  void (^_answer)(UBPermissionAnswer answer);
}

- (instancetype)initWithKinds:(UBPermissionKind)kinds
                       origin:(NSString*)origin
                     promptID:(uint64_t)promptID
                       answer:(void (^)(UBPermissionAnswer answer))answer {
  if ((self = [super init])) {
    _kinds = kinds;
    _origin = [origin copy];
    _promptID = promptID;
    _answer = [answer copy];
  }
  return self;
}

- (BOOL)isAnswered {
  return _answer == nil;
}

- (void)answer:(UBPermissionAnswer)answer {
  void (^once)(UBPermissionAnswer) = _answer;
  _answer = nil;
  if (once) once(answer);
}

- (void)dealloc {
  if (_answer) _answer(UBPermissionAnswerDismiss);
}

@end

@interface UBPageNotification ()
@property(nonatomic, readwrite) BOOL isClose;
@property(nonatomic, readwrite, copy) NSString* url;
@property(nonatomic, readwrite, copy) NSString* frameID;
@property(nonatomic, readwrite) NSInteger number;
@property(nonatomic, readwrite, copy) NSString* title;
@property(nonatomic, readwrite, copy) NSString* body;
@property(nonatomic, readwrite, copy) NSString* tag;
@property(nonatomic, readwrite) BOOL silent;
@end

@implementation UBPageNotification
@end

@implementation UBPageMenuTarget

- (instancetype)initWithPageURL:(NSString*)pageURL
                        linkURL:(NSString*)linkURL
                       mediaURL:(NSString*)mediaURL
                          media:(UBMediaKind)media
                      selection:(NSString*)selection {
  if ((self = [super init])) {
    _pageURL = [pageURL copy];
    _linkURL = [linkURL copy];
    _mediaURL = [mediaURL copy];
    _media = media;
    _selection = [selection copy];
  }
  return self;
}

@end

@implementation UBPageMenuItem

- (instancetype)initWithTitle:(NSString*)title followsCopy:(BOOL)followsCopy action:(void (^)(void))action {
  if ((self = [super init])) {
    _title = [title copy];
    _followsCopy = followsCopy;
    _action = [action copy];
  }
  return self;
}

@end

@implementation UBTab {
  /// The app's items of the context menu opened last.
  NSArray<UBPageMenuItem*>* _menuItems;
  /// Prompts Chromium waits on, by its id.
  NSMutableDictionary<NSNumber*, UBPermissionRequest*>* _permissionPrompts;
  CefRefPtr<UBTabClient> _client;
  CefRefPtr<CefBrowser> _browser;
  CefRefPtr<UBDevToolsClient> _devTools;  // from the request until OnBeforeClose
  NSView* _devToolsView;                  // the DevTools browser's parent view
  NSWindow* _devToolsWindow;              // ours, made the first time DevTools undock
  UBDevToolsDock _devToolsDock;
  NSRect _devToolsInspectedPageBounds;  // NSZeroRect: the frontend has not said yet
  NSString* _pendingURL;
  NSString* _faviconURL;  // icon being shown or downloaded
  NSInteger _blockedCount;  // requests blocked since the address last changed
  BOOL _blockedStatePending;  // a stateChanged for the count is queued
  BOOL _closing;
  void (^_mediaCheck)(BOOL);  // waiting for a frame to say it plays sound
  NSMutableSet<NSString*>* _pictureInPictureFrames;  // frames with a video in picture-in-picture
  NSInteger _autoEnter;           // counts enterPictureInPicture calls (the latest one wins)
  BOOL _autoEnterPending;         // asked, the page hasn't entered yet
  BOOL _autoEnterCancelled;       // and since then the user came back: leave once it enters
  CefRefPtr<CefUnresponsiveProcessCallback> _unresponsive;  // while not responding
  NSString* _findText;  // what Find in Page searches
  /// Our open protocol calls, by id, and the observer that hears their replies meanwhile.
  NSMutableDictionary<NSNumber*, void (^)(NSData* _Nullable)>* _protocolCalls;
  CefRefPtr<CefRegistration> _protocolRegistration;
  int _lastProtocolCall;
}

@synthesize url = _url;

// Usun's own pages (InternalPage in UsunCore) have chrome:// addresses the engine has no
// page for, and it refuses them without a back/forward entry. They load as an empty
// about:blank page with the page's name as its fragment, which Usun draws over.
static NSString* EngineURL(NSString* url) {
  NSString* lower = url.lowercaseString;
  if ([lower isEqualToString:@"chrome://history"] || [lower isEqualToString:@"chrome://history/"]) {
    return @"about:blank#history";
  }
  return url;
}

- (instancetype)initWithURL:(NSString*)url profile:(UBProfileContext*)profile {
  if (!(self = [super init])) {
    return nil;
  }
  url = EngineURL(url);
  _view = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 800, 600)];
  _view.autoresizesSubviews = YES;
  _url = [url copy];
  _title = @"";
  _pictureInPictureFrames = [NSMutableSet set];
  _client = new UBTabClient(self);

  CefWindowInfo window_info;
  window_info.SetAsChild((__bridge void*)_view, CefRect(0, 0, 800, 600));
  CefBrowserSettings browser_settings;
  CefRefPtr<CefDictionaryValue> extra_info = CefDictionaryValue::Create();
  extra_info->SetBool(UB_TAB_EXTRA_INFO_KEY, true);
  bool created = CefBrowserHost::CreateBrowser(window_info, _client, url.UTF8String,
                                               browser_settings, extra_info,
                                               [profile requestContext]);
  if (created) {
    [UBEngine tabDidOpen:self];
  } else {
    // No browser will ever exist: a closed, empty tab that the engine does not track.
    NSLog(@"Usun: could not create a browser for %@", url);
    _client = nullptr;
    _closing = YES;
    _isClosed = YES;
  }
  return self;
}

- (void)loadURL:(NSString*)url {
  url = EngineURL(url);
  if (_browser) {
    [self clearCrashed];
    _browser->GetMainFrame()->LoadURL(url.UTF8String);
  } else {
    _pendingURL = [url copy];
  }
}

- (void)goBack {
  if (_browser && _browser->CanGoBack()) {
    [self clearCrashed];
    _browser->GoBack();
  }
}

- (void)goForward {
  if (_browser && _browser->CanGoForward()) {
    [self clearCrashed];
    _browser->GoForward();
  }
}

- (void)reload {
  if (!_browser) {
    return;
  }
  [self clearCrashed];
  _browser->Reload();
}

/// A navigation brings a crashed page back in a new renderer.
- (void)clearCrashed {
  if (self.isCrashed) {
    self.isCrashed = NO;
    [self stateChanged];
  }
}

- (void)stopLoading {
  if (_browser) _browser->StopLoad();
}

- (void)requestClose {
  if (_closing) {
    return;
  }
  if (!_browser) {
    [self close];  // not created yet: there is no page to ask
    return;
  }
  // Runs the page's onbeforeunload; the user may choose to stay. If the page closes,
  // DoClose and OnBeforeClose follow as usual.
  _browser->GetHost()->CloseBrowser(false);
}

- (void)close {
  if (_closing) {
    return;
  }
  _closing = YES;
  if (_browser) {
    [self closeDevTools];
    _browser->GetHost()->CloseBrowser(true);
  }
  // Not created yet: browserCreated: closes it as soon as it exists.
}

- (void)focusPage {
  if (_browser) {
    _browser->GetHost()->SetFocus(true);
  }
}

- (BOOL)canZoom:(UBZoomCommand)command {
  return _browser && _browser->GetHost()->CanZoom(ToCefZoomCommand(command));
}

- (void)zoom:(UBZoomCommand)command {
  if (_browser) {
    _browser->GetHost()->Zoom(ToCefZoomCommand(command));
  }
}

- (void)findText:(NSString*)text forward:(BOOL)forward {
  if (_browser && !_closing && text.length > 0) {
    _findText = [text copy];
    _browser->GetHost()->Find(CefString(text.UTF8String), forward, /*matchCase=*/false,
                              /*findNext=*/true);  // false would only count, selecting no match
  }
}

- (void)stopFinding {
  if (_browser && !_closing) {
    _findText = nil;
    _browser->GetHost()->StopFinding(true);
  }
}

/// CEF 158 asks Chromium to find without scrolling to the match (chromiumembedded/cef#4372,
/// fixed in later versions), so the page is scrolled here. `rect`: where the match is now,
/// seen from the page's top left corner. Its text is looked up there, so that a box that
/// scrolls inside the page scrolls too; otherwise only the page does.
- (void)scrollToMatch:(NSRect)rect {
  if (!_browser || _closing || !_findText || NSIsEmptyRect(rect)) {
    return;
  }
  NSData* text = [NSJSONSerialization dataWithJSONObject:@[ _findText ] options:0 error:nil];
  NSString* script = [NSString stringWithFormat:
      @"((text, x, y, w, h) => {"
       "  const scale = %f;"
       "  x /= scale; y /= scale; w /= scale; h /= scale;"
       "  const wanted = text.toLowerCase();"
       "  const near = (r, dx, dy) => Math.abs(r.left + dx - x) < 3 && Math.abs(r.top + dy - y) < 3;"
       "  const look = (root, dx, dy) => {"
       "    const doc = root.ownerDocument || root;"
       "    const walker = doc.createTreeWalker(root, NodeFilter.SHOW_TEXT | NodeFilter.SHOW_ELEMENT);"
       "    for (let node; (node = walker.nextNode());) {"
       "      if (node.nodeType === 1) {"
       "        let inner = node.shadowRoot, ix = dx, iy = dy;"
       "        if (node.localName === 'iframe') {"
       "          try { inner = node.contentDocument; } catch { inner = null; }"
       "          const r = node.getBoundingClientRect();"
       "          ix += r.left + node.clientLeft; iy += r.top + node.clientTop;"
       "        }"
       "        const found = inner && look(inner, ix, iy);"
       "        if (found) return found;"
       "        continue;"
       "      }"
       "      const lower = node.data.toLowerCase();"
       "      if (lower.length !== node.data.length) continue;"
       "      for (let at = lower.indexOf(wanted); at >= 0; at = lower.indexOf(wanted, at + 1)) {"
       "        const range = doc.createRange();"
       "        range.setStart(node, at); range.setEnd(node, at + wanted.length);"
       "        if (near(range.getBoundingClientRect(), dx, dy)) return range;"
       "      }"
       "    }"
       "    return null;"
       "  };"
       "  const shift = (from, to, low, high) => from >= low && to <= high ? 0 : (from + to - low - high) / 2;"
       "  const range = look(document, 0, 0);"
       "  if (!range) {"
       "    scrollBy({left: shift(x, x + w, 0, innerWidth), top: shift(y, y + h, 0, innerHeight), behavior: 'instant'});"
       "    return;"
       "  }"
       "  const start = range.startContainer;"
       "  for (let el = start.parentNode; el; el = el.parentNode || el.host) {"
       "    if (el.nodeType !== 1 || el === el.ownerDocument.scrollingElement) continue;"
       "    if (el.scrollHeight <= el.clientHeight && el.scrollWidth <= el.clientWidth) continue;"
       "    const style = getComputedStyle(el);"
       "    if (style.overflowY === 'visible' && style.overflowX === 'visible') continue;"
       "    const r = range.getBoundingClientRect(), box = el.getBoundingClientRect();"
       "    const left = box.left + el.clientLeft, top = box.top + el.clientTop;"
       "    el.scrollBy({left: shift(r.left, r.right, left, left + el.clientWidth),"
       "                 top: shift(r.top, r.bottom, top, top + el.clientHeight), behavior: 'instant'});"
       "  }"
       "  let r = range.getBoundingClientRect(), dx = 0, dy = 0;"
       "  for (let view = start.ownerDocument.defaultView; view; view = view.frameElement && view.parent) {"
       "    view.scrollBy({left: shift(r.left + dx, r.right + dx, 0, view.innerWidth),"
       "                   top: shift(r.top + dy, r.bottom + dy, 0, view.innerHeight), behavior: 'instant'});"
       "    r = range.getBoundingClientRect();"
       "    const frame = view.frameElement;"
       "    if (!frame) break;"
       "    const f = frame.getBoundingClientRect();"
       "    dx += f.left + frame.clientLeft; dy += f.top + frame.clientTop;"
       "  }"
       "})(...%@, %f, %f, %f, %f)",
      std::pow(1.2, _browser->GetHost()->GetZoomLevel()),
      [[NSString alloc] initWithData:text encoding:NSUTF8StringEncoding],
      rect.origin.x, rect.origin.y, rect.size.width, rect.size.height];
  [self call:@"Runtime.evaluate" params:@{@"expression" : script} reply:^(NSData*) {}];
}

- (void)foundMatch:(NSInteger)active of:(NSInteger)count at:(NSRect)rect isFinal:(BOOL)isFinal {
  if (isFinal && active > 0) {
    [self scrollToMatch:rect];
  }
  if ([self.delegate respondsToSelector:@selector(tab:foundMatch:of:isFinal:)]) {
    [self.delegate tab:self foundMatch:active of:count isFinal:isFinal];
  }
}

#pragma mark - Screenshots

/// Sends a protocol call; `reply` gets its whole answer, or nil if none came.
- (void)call:(NSString*)method params:(NSDictionary*)params reply:(void (^)(NSData* _Nullable message))reply {
  if (!_browser || _closing) {
    dispatch_async(dispatch_get_main_queue(), ^{ reply(nil); });
    return;
  }
  if (!_protocolCalls) {
    _protocolCalls = [NSMutableDictionary dictionary];
  }
  if (!_protocolRegistration) {
    _protocolRegistration = _browser->GetHost()->AddDevToolsMessageObserver(new UBTabProtocolObserver(self));
  }
  const int number = kTabMessageIDBase + ++_lastProtocolCall;
  _protocolCalls[@(number)] = [reply copy];
  NSData* message = [NSJSONSerialization dataWithJSONObject:@{@"id" : @(number), @"method" : method, @"params" : params}
                                                    options:0
                                                      error:nil];
  _browser->GetHost()->SendDevToolsMessage(message.bytes, message.length);
  // A hung page never answers.
  __weak UBTab* weakSelf = self;
  dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 15 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{
    [weakSelf protocolReply:nil number:number];
  });
}

- (void)protocolReply:(NSData*)message number:(int)number {
  NSArray<void (^)(NSData*)>* replies = nil;
  if (number == 0) {
    replies = _protocolCalls.allValues;
    [_protocolCalls removeAllObjects];
  } else if (void (^reply)(NSData*) = _protocolCalls[@(number)]) {
    replies = @[ reply ];
    [_protocolCalls removeObjectForKey:@(number)];
  }
  if (_protocolCalls.count == 0) {
    _protocolRegistration = nullptr;
  }
  for (void (^reply)(NSData*) in replies) {
    reply(message);
  }
}

- (void)measurePage:(void (^)(NSSize))completion {
  [self call:@"Page.getLayoutMetrics" params:@{} reply:^(NSData* message) {
    id parsed = message ? [NSJSONSerialization JSONObjectWithData:message options:0 error:nil] : nil;
    NSDictionary* result = [parsed isKindOfClass:NSDictionary.class] ? parsed[@"result"] : nil;
    const double zoom = [result[@"cssVisualViewport"][@"zoom"] doubleValue] ?: 1;
    completion(NSMakeSize([result[@"cssContentSize"][@"width"] doubleValue] * zoom,
                          [result[@"cssContentSize"][@"height"] doubleValue] * zoom));
  }];
}

- (void)scrollPageTo:(NSPoint)position completion:(void (^)(NSPoint))completion {
  // The timer: a page whose window is covered gets no animation frames.
  NSString* script = [NSString stringWithFormat:
      @"(async () => {"
       "  const old = [scrollX, scrollY];"
       "  scrollTo({left: %f, top: %f, behavior: 'instant'});"
       "  await new Promise((done) => { requestAnimationFrame(() => requestAnimationFrame(done)); setTimeout(done, 300); });"
       "  return old;"
       "})()", position.x, position.y];
  [self call:@"Runtime.evaluate"
      params:@{@"expression" : script, @"awaitPromise" : @YES, @"returnByValue" : @YES}
       reply:^(NSData* message) {
         id parsed = message ? [NSJSONSerialization JSONObjectWithData:message options:0 error:nil] : nil;
         id old = [parsed isKindOfClass:NSDictionary.class] ? parsed[@"result"][@"result"][@"value"] : nil;
         const BOOL valid = [old isKindOfClass:NSArray.class] && [old count] == 2;
         completion(valid ? NSMakePoint([old[0] doubleValue], [old[1] doubleValue]) : NSZeroPoint);
       }];
}

- (void)revealPageFrom:(double)top completion:(void (^)(double))completion {
  // Steps shorter than the window, so every part is once well inside it.
  NSString* script = [NSString stringWithFormat:
      @"(async () => {"
       "  const wait = (ms) => new Promise((done) => setTimeout(done, ms));"
       "  let top = %f;"
       "  for (let i = 0; i < 6; i++) {"
       "    scrollTo({left: 0, top, behavior: 'instant'});"
       "    await wait(80);"
       // Two frames drawn here, or the page never learns this part was in view. The timer as
       // above; after it, the frame may still come.
       "    await Promise.race([new Promise((done) => requestAnimationFrame(() => requestAnimationFrame(done))), wait(1000)]);"
       "    await wait(20);"
       "    if (top + innerHeight >= document.documentElement.scrollHeight - 1) return -1;"
       "    top += Math.max(innerHeight * 0.7, 100);"
       "  }"
       "  return top;"
       "})()", top];
  [self call:@"Runtime.evaluate"
      params:@{@"expression" : script, @"awaitPromise" : @YES, @"returnByValue" : @YES}
       reply:^(NSData* message) {
         id parsed = message ? [NSJSONSerialization JSONObjectWithData:message options:0 error:nil] : nil;
         id next = [parsed isKindOfClass:NSDictionary.class] ? parsed[@"result"][@"result"][@"value"] : nil;
         completion([next isKindOfClass:NSNumber.class] ? [next doubleValue] : -1);
       }];
}

- (void)settlePage:(void (^)(void))completion {
  // The half second first: scripts start some animations late, or run them without the
  // browser knowing.
  NSString* script =
      @"(async () => {"
       "  const wait = (ms) => new Promise((done) => setTimeout(done, ms));"
       "  await wait(500);"
       "  const images = [...document.images].filter((image) => !image.complete && image.currentSrc)"
       "    .map((image) => new Promise((done) => { image.addEventListener('load', done); image.addEventListener('error', done); }));"
       "  const moving = document.getAnimations().filter((animation) => animation.playState === 'running'"
       "    && animation.timeline instanceof DocumentTimeline && isFinite(animation.effect?.getComputedTiming().endTime))"
       "    .map((animation) => animation.finished);"
       "  await Promise.race([Promise.allSettled([...images, ...moving]), wait(2500)]);"
       "})()";
  [self call:@"Runtime.evaluate"
      params:@{@"expression" : script, @"awaitPromise" : @YES, @"returnByValue" : @YES}
       reply:^(NSData* message) { completion(); }];
}

- (void)captureWithParams:(NSDictionary*)params completion:(void (^)(CGImageRef _Nullable))completion {
  NSMutableDictionary* all = [@{@"format" : @"png", @"optimizeForSpeed" : @YES} mutableCopy];
  [all addEntriesFromDictionary:params];
  [self call:@"Page.captureScreenshot" params:all reply:^(NSData* message) {
    if (!message) {
      completion(nil);
      return;
    }
    // Megabytes of base64 and PNG: not on the main thread.
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
      id parsed = [NSJSONSerialization JSONObjectWithData:message options:0 error:nil];
      NSString* text = [parsed isKindOfClass:NSDictionary.class] ? parsed[@"result"][@"data"] : nil;
      NSData* png = text ? [[NSData alloc] initWithBase64EncodedString:text options:0] : nil;
      id image = nil;
      if (png) {
        if (CGImageSourceRef source = CGImageSourceCreateWithData((__bridge CFDataRef)png, nullptr)) {
          NSDictionary* options = @{(__bridge NSString*)kCGImageSourceShouldCacheImmediately : @YES};
          image = CFBridgingRelease(CGImageSourceCreateImageAtIndex(source, 0, (__bridge CFDictionaryRef)options));
          CFRelease(source);
        }
      } else {
        NSLog(@"Usun: the page could not be captured: %@", parsed[@"error"][@"message"]);
      }
      dispatch_async(dispatch_get_main_queue(), ^{ completion((__bridge CGImageRef)image); });
    });
  }];
}

- (void)captureVisiblePage:(void (^)(CGImageRef _Nullable))completion {
  [self captureWithParams:@{} completion:completion];
}

- (void)capturePageRect:(NSRect)rect scale:(double)scale completion:(void (^)(CGImageRef _Nullable))completion {
  NSDictionary* clip = @{
    @"x" : @(NSMinX(rect)), @"y" : @(NSMinY(rect)),
    @"width" : @(NSWidth(rect)), @"height" : @(NSHeight(rect)), @"scale" : @(scale)
  };
  [self captureWithParams:@{@"clip" : clip, @"captureBeyondViewport" : @YES} completion:completion];
}

#pragma mark - DevTools

namespace {
UBDevToolsDock g_default_devtools_dock = UBDevToolsDockRight;
}  // namespace

+ (NSString*)devToolsWindowIdentifier {
  return @"dev.usun.browser.devtools";
}

+ (UBDevToolsDock)defaultDevToolsDock {
  return g_default_devtools_dock;
}

+ (void)setDefaultDevToolsDock:(UBDevToolsDock)dock {
  g_default_devtools_dock = dock;
}

- (BOOL)hasDevTools {
  return _devTools && _devTools->IsOpen();
}

- (BOOL)devToolsSharesProfile {
  if (!_browser || !self.hasDevTools) {
    return NO;
  }
  CefRefPtr<CefRequestContext> page = _browser->GetHost()->GetRequestContext();
  CefRefPtr<CefRequestContext> devTools = _devTools->Browser()->GetHost()->GetRequestContext();
  return page && devTools && !page->GetCachePath().empty() && devTools->IsSharingWith(page);
}

- (BOOL)devToolsIsConnected {
  return self.hasDevTools && _devTools->IsConnected();
}

- (void)chooseDevToolsDockInFrontend:(UBDevToolsDock)dock {
  if (self.hasDevTools) {
    _devTools->ChooseDockInFrontend(dock);
  }
}

- (void)clickDevToolsCloseButton {
  if (self.hasDevTools) {
    _devTools->ClickCloseButton();
  }
}

- (NSView*)dockedDevToolsView {
  return _devTools && _devToolsDock != UBDevToolsDockUndocked ? _devToolsView : nil;
}

- (NSRect)devToolsInspectedPageBounds {
  return self.dockedDevToolsView ? _devToolsInspectedPageBounds : NSZeroRect;
}

- (void)devToolsInspectedPageBoundsChanged:(NSRect)bounds {
  // An undocked frontend fills its window; what it sent on its way there is out of date.
  if (!_devTools || _devToolsDock == UBDevToolsDockUndocked ||
      NSEqualRects(bounds, _devToolsInspectedPageBounds)) {
    return;
  }
  _devToolsInspectedPageBounds = bounds;
  [self notifyDevToolsChanged];
}

- (NSWindow*)devToolsWindow {
  return _devTools && _devToolsDock == UBDevToolsDockUndocked ? _devToolsWindow : nil;
}

- (void)showDevTools {
  [self openDevToolsInspecting:nil];
}

- (void)inspectElementAtPoint:(NSPoint)point {
  [self openDevToolsInspecting:[NSValue valueWithPoint:point]];
}

- (void)openDevToolsInspecting:(nullable NSValue*)point {
  if (!_browser || _closing || UBEngine.isQuitting) {
    return;
  }
  if (!_devTools) {
    _devToolsDock = UBTab.defaultDevToolsDock;
    _devToolsView = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 500, 600)];
    _devToolsView.autoresizesSubviews = YES;
    CefRefPtr<UBDevToolsClient> client = new UBDevToolsClient(self, _browser);
    [UBEngine devToolsDidOpen:client.get()];
    _devTools = client;
    // In place before the browser exists, so it is created at its real size.
    [self placeDevToolsView];
    if (!client->Create(_devToolsView, _devToolsDock)) {
      NSLog(@"Usun: could not create a DevTools browser for %@", self.url);
      client->Abandon();
      [self forgetDevTools];
      return;
    }
  } else if (_devToolsDock == UBDevToolsDockUndocked) {
    [_devToolsWindow makeKeyAndOrderFront:nil];
  }
  if (point) {
    CefPoint at;
    at.Set((int)point.pointValue.x, (int)point.pointValue.y);
    _devTools->InspectElementAt(at);
  }
  _devTools->Focus();
}

- (void)moveDevToolsTo:(UBDevToolsDock)dock {
  [self moveDevToolsTo:dock tellFrontend:YES];
}

- (void)moveDevToolsTo:(UBDevToolsDock)dock tellFrontend:(BOOL)tellFrontend {
  if (!_devTools || dock == _devToolsDock) {
    return;
  }
  _devToolsDock = dock;
  if (dock == UBDevToolsDockUndocked) {
    _devToolsInspectedPageBounds = NSZeroRect;  // the next docked layout sends new ones
  }
  [self placeDevToolsView];
  if (tellFrontend) {
    _devTools->SetFrontendDock(dock);
  }
  _devTools->Focus();
}

- (void)devToolsFrontendChoseDock:(UBDevToolsDock)dock {
  if (!_devTools || dock == _devToolsDock) {
    return;  // also the frontend storing the state it was opened with
  }
  [self moveDevToolsTo:dock tellFrontend:NO];
  id<UBTabDelegate> delegate = self.delegate;
  if ([delegate respondsToSelector:@selector(tab:devToolsDidMoveTo:)]) {
    [delegate tab:self devToolsDidMoveTo:dock];
  }
}

/// Puts the DevTools view where `_devToolsDock` says: in our own window when undocked,
/// otherwise wherever the delegate lays out `dockedDevToolsView`. The browser moves with
/// its view, so DevTools keep their state.
- (void)placeDevToolsView {
  if (_devToolsDock == UBDevToolsDockUndocked) {
    NSWindow* window = _devToolsWindow ?: [self makeDevToolsWindow];
    [_devToolsView removeFromSuperview];
    _devToolsView.frame = window.contentView.bounds;
    _devToolsView.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
    [window.contentView addSubview:_devToolsView];
    [self notifyDevToolsChanged];
    [window makeKeyAndOrderFront:nil];
  } else {
    if (_devToolsWindow) {
      [_devToolsView removeFromSuperview];
      [_devToolsWindow orderOut:nil];
    }
    [self notifyDevToolsChanged];
  }
}

- (void)notifyDevToolsChanged {
  id<UBTabDelegate> delegate = self.delegate;
  if ([delegate respondsToSelector:@selector(tabDevToolsDidChange:)]) {
    [delegate tabDevToolsDidChange:self];
  }
}

/// The undocked DevTools window, next to the inspected page's window.
- (NSWindow*)makeDevToolsWindow {
  NSWindow* window = [[NSWindow alloc]
      initWithContentRect:NSMakeRect(0, 0, 1000, 700)
                styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable |
                          NSWindowStyleMaskMiniaturizable | NSWindowStyleMaskResizable
                  backing:NSBackingStoreBuffered
                    defer:NO];
  window.releasedWhenClosed = NO;
  window.identifier = UBTab.devToolsWindowIdentifier;
  window.title = self.devToolsTitle;
  window.minSize = NSMakeSize(400, 300);
  window.delegate = self;
  window.tabbingMode = NSWindowTabbingModeDisallowed;
  NSWindow* pageWindow = _view.window;
  if (pageWindow) {
    NSRect frame = window.frame;
    NSRect page = pageWindow.frame;
    frame.origin = NSMakePoint(NSMinX(page) + 40, NSMaxY(page) - 40 - NSHeight(frame));
    NSRect visible = (pageWindow.screen ?: NSScreen.mainScreen).visibleFrame;
    frame.origin.x = MAX(NSMinX(visible), MIN(frame.origin.x, NSMaxX(visible) - NSWidth(frame)));
    frame.origin.y = MAX(NSMinY(visible), MIN(frame.origin.y, NSMaxY(visible) - NSHeight(frame)));
    [window setFrame:frame display:NO];
  } else {
    [window center];
  }
  _devToolsWindow = window;
  return window;
}

/// The red button of the undocked window closes DevTools; the window goes when they have.
- (BOOL)windowShouldClose:(NSWindow*)sender {
  [self closeDevTools];
  return NO;
}

- (void)closeDevTools {
  if (!_devTools) {
    return;
  }
  if (_devTools->IsOpen()) {
    _devTools->Close();  // devToolsClosed: follows
  } else if (!_devTools->WasCreated()) {
    // Not created yet: it closes itself as soon as it exists (its tab no longer wants it).
    _devTools->Abandon();
    [self forgetDevTools];
  }
}

- (NSString*)devToolsTitle {
  NSString* page = self.title.length > 0 ? self.title : self.url;
  return [NSString stringWithFormat:@"DevTools \u2014 %@", page];
}

- (void)devToolsCreated {
  NSView* browserView = (__bridge NSView*)_devTools->Browser()->GetHost()->GetWindowHandle();
  browserView.frame = _devToolsView.bounds;
  browserView.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
  [self notifyDevToolsChanged];
}

- (void)devToolsClosed:(UBDevToolsClient*)client {
  if (_devTools.get() != client) {
    return;  // an earlier DevTools browser of this tab
  }
  [self forgetDevTools];
}

/// Takes the DevTools view and window away (on the next run-loop turn for the view, as
/// for a closing tab) and tells the delegate.
- (void)forgetDevTools {
  _devTools = nullptr;
  _devToolsInspectedPageBounds = NSZeroRect;
  NSView* view = _devToolsView;
  _devToolsView = nil;
  NSWindow* window = _devToolsWindow;
  _devToolsWindow = nil;
  window.delegate = nil;
  [window orderOut:nil];
  dispatch_async(dispatch_get_main_queue(), ^{
    [view removeFromSuperview];
    [window close];
  });
  [self notifyDevToolsChanged];
}

/// The DevTools window's title follows the page's title.
- (void)updateDevToolsTitle {
  NSString* title = self.devToolsTitle;
  if (_devToolsWindow && ![_devToolsWindow.title isEqualToString:title]) {
    _devToolsWindow.title = title;
  }
}

#pragma mark - UBTabClient callbacks

- (void)browserCreated:(CefRefPtr<CefBrowser>)browser {
  _browser = browser;
  NSView* browserView = (__bridge NSView*)browser->GetHost()->GetWindowHandle();
  browserView.frame = _view.bounds;
  browserView.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
  if (_closing) {
    // close was called before the browser existed. Close it on the next run-loop
    // turn rather than from inside CEF's OnAfterCreated callback.
    CefRefPtr<CefBrowser> pending = browser;
    dispatch_async(dispatch_get_main_queue(), ^{
      pending->GetHost()->CloseBrowser(true);
    });
    return;
  }
  if (_pendingURL) {
    _browser->GetMainFrame()->LoadURL(_pendingURL.UTF8String);
    _pendingURL = nil;
  }
}

- (void)browserClosed {
  [self protocolReply:nil number:0];
  [_pictureInPictureFrames removeAllObjects];
  _browser = nullptr;
  _rendererPID = 0;
  _unresponsive = nullptr;
  _isUnresponsive = NO;
  if (_devTools) {
    // DevTools of a closed page have nothing to show. One that was requested but never
    // created will not be now: stop waiting for it (it closes itself if it appears).
    if (_devTools->IsOpen()) {
      _devTools->Close();
    } else if (!_devTools->WasCreated()) {
      _devTools->Abandon();
    }
    [self forgetDevTools];
  }
  _client = nullptr;
  _isClosed = YES;
  [UBEngine tabDidClose:self];
  [UBDownloads.shared tabClosed:self];
  id<UBTabDelegate> delegate = self.delegate;
  if ([delegate respondsToSelector:@selector(tabDidClose:)]) {
    [delegate tabDidClose:self];
  }
}

- (void)releaseEngineObjects {
  [self protocolReply:nil number:0];
  _unresponsive = nullptr;
  _browser = nullptr;
  _devTools = nullptr;
  _client = nullptr;
  _closing = YES;
  _isClosed = YES;
}

- (void)stateChanged {
  [self updateDevToolsTitle];
  [self.delegate tabDidChangeState:self];
}

- (void)mainFrameURLChanged:(NSString*)url {
  NSString* oldHost = [NSURL URLWithString:_url].host;
  NSString* newHost = [NSURL URLWithString:url].host;
  _url = [url copy];
  if (!(oldHost && newHost && [oldHost isEqualToString:newHost])) {
    // Another site: its icon is not ours any more.
    self.favicon = nil;
    _faviconURL = nil;
  }
  id<UBTabDelegate> delegate = self.delegate;
  if ([delegate respondsToSelector:@selector(tab:didCommitURL:)]) {
    [delegate tab:self didCommitURL:_url];
  }
  _blockedCount = 0;
  [self stateChanged];
}

- (NSInteger)blockedCount {
  return _blockedCount;
}

- (void)startDownloadOfURL:(NSString*)url {
  if (_browser) {
    _browser->GetHost()->StartDownload(url.UTF8String);
  }
}

- (int)browserIdentifier {
  return _browser ? _browser->GetIdentifier() : 0;
}

- (void)requestWasBlocked:(NSString*)siteKey {
  if (UBBlocker::SiteKey(_url ? std::string(_url.UTF8String) : std::string()) !=
      std::string(siteKey.UTF8String)) {
    return;  // counted for another page
  }
  _blockedCount += 1;
  // A page can have hundreds of blocked requests: tell the delegate once per run-loop turn.
  if (_blockedStatePending) {
    return;
  }
  _blockedStatePending = YES;
  __weak UBTab* weakSelf = self;
  dispatch_async(dispatch_get_main_queue(), ^{
    UBTab* tab = weakSelf;
    if (!tab) return;
    tab->_blockedStatePending = NO;
    if (!tab.isClosed) [tab stateChanged];
  });
}

- (CefRefPtr<CefBrowser>)engineBrowser {
  return _closing ? nullptr : _browser;
}

- (void)mainFrameLoaded {
}

- (void)contentResized:(NSSize)size {
}

- (void)extensionPageOpensURL:(NSString*)url {
  NSURLComponents* own = _browser ? [NSURLComponents componentsWithString:ToNSString(_browser->GetMainFrame()->GetURL())] : nil;
  NSURLComponents* target = [NSURLComponents componentsWithString:url];
  if (![own.scheme isEqualToString:@"chrome-extension"] || !target) {
    return;
  }
  const BOOL isWeb = [target.scheme isEqualToString:@"https"] || [target.scheme isEqualToString:@"http"];
  if (!isWeb && !([target.scheme isEqualToString:own.scheme] && [target.host isEqualToString:own.host])) {
    return;
  }
  // Not from inside CEF's callback: the new tab creates another browser.
  dispatch_async(dispatch_get_main_queue(), ^{
    [self popupRequestedWithURL:url background:NO];
  });
}

- (void)popupRequestedWithURL:(NSString*)url background:(BOOL)background {
  id<UBTabDelegate> delegate = self.delegate;
  if ([delegate respondsToSelector:@selector(tab:wantsNewTabWithURL:background:)]) {
    [delegate tab:self wantsNewTabWithURL:url background:background];
  } else {
    [self loadURL:url];
  }
}

- (NSArray<UBPageMenuItem*>*)menuItemsForTarget:(UBPageMenuTarget*)target {
  id<UBTabDelegate> delegate = self.delegate;
  _menuItems = [delegate respondsToSelector:@selector(tab:menuItemsForTarget:)]
                   ? [delegate tab:self menuItemsForTarget:target]
                   : @[];
  return _menuItems;
}

- (void)chooseMenuItem:(NSUInteger)index {
  if (index < _menuItems.count && _menuItems[index].action) {
    _menuItems[index].action();
  }
}

- (void)copyImageAtURL:(NSString*)url {
  if (_browser) {
    _browser->GetHost()->DownloadImage(url.UTF8String, false, 0, false, new UBCopyImageCallback());
  }
}

- (void)readMenuAtPoint:(NSPoint)point completion:(void (^)(NSArray<NSString*>*))completion {
  if (!_browser) {
    return;
  }
  self.menuReader = completion;
  CefMouseEvent event;
  event.x = (int)point.x;
  event.y = (int)point.y;
  _browser->GetHost()->SendMouseClickEvent(event, MBT_RIGHT, false, 1);
  _browser->GetHost()->SendMouseClickEvent(event, MBT_RIGHT, true, 1);
}

- (void)externalURLRequested:(NSString*)url userGesture:(BOOL)userGesture requester:(NSString*)requester {
  id<UBTabDelegate> delegate = self.delegate;
  if (!_closing && [delegate respondsToSelector:@selector(tab:wantsExternalURL:userGesture:requester:)]) {
    [delegate tab:self wantsExternalURL:url userGesture:userGesture requester:requester];
  }
}

- (void)viewSourceRequested {
  id<UBTabDelegate> delegate = self.delegate;
  if ([delegate respondsToSelector:@selector(tabWantsToViewSource:)]) {
    [delegate tabWantsToViewSource:self];
  }
}

- (void)evaluateWithUserGesture:(const char*)script {
  if (!_browser || _closing) {
    return;
  }
  CefRefPtr<CefDictionaryValue> params = CefDictionaryValue::Create();
  params->SetString("expression", script);
  params->SetBool("userGesture", true);
  params->SetBool("awaitPromise", true);
  _browser->GetHost()->ExecuteDevToolsMethod(0, "Runtime.evaluate", params);
}

- (void)enterPictureInPicture {
  // Entering takes a moment (YouTube: a few hundred ms). The user may come back first:
  // exitPictureInPicture then finds nothing to bring back, so remember to, once it enters.
  const NSInteger ask = ++_autoEnter;
  _autoEnterPending = YES;
  _autoEnterCancelled = NO;
  [self evaluateWithUserGesture:kEnterPictureInPictureScript];
  __weak UBTab* weakSelf = self;
  dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 3 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{
    UBTab* tab = weakSelf;
    if (tab && tab->_autoEnter == ask) {
      tab->_autoEnterPending = NO;  // no video qualified, or it failed
    }
  });
}

- (void)runInEveryFrame:(const char*)script {
  if (!_browser || _closing) {
    return;
  }
  std::vector<CefString> frames;
  _browser->GetFrameIdentifiers(frames);
  for (const CefString& identifier : frames) {
    if (CefRefPtr<CefFrame> frame = _browser->GetFrameByIdentifier(identifier)) {
      frame->ExecuteJavaScript(script, CefString(), 0);
    }
  }
}

/// The main frame through DevTools (no page policy can stop it), every frame directly
/// (a video of an iframe). Each script does nothing where no video is in picture-in-picture.
- (void)runInPage:(const char*)script {
  if (!_browser || _closing) {
    return;
  }
  CefRefPtr<CefDictionaryValue> params = CefDictionaryValue::Create();
  params->SetString("expression", script);
  _browser->GetHost()->ExecuteDevToolsMethod(0, "Runtime.evaluate", params);
  [self runInEveryFrame:script];
}

- (void)exitPictureInPicture {
  if (_autoEnterPending) {
    _autoEnterCancelled = YES;
  }
  [self runInPage:kExitPictureInPictureScript];
}

- (void)closePictureInPicture {
  _autoEnterPending = NO;
  [self runInPage:kClosePictureInPictureScript];
}

- (void)pictureInPictureWantsTab {
  id<UBTabDelegate> delegate = self.delegate;
  if ([delegate respondsToSelector:@selector(tabWantsToBeShown:)]) {
    [delegate tabWantsToBeShown:self];
  }
}

- (BOOL)isInPictureInPicture {
  return _pictureInPictureFrames.count > 0;
}

- (void)frame:(NSString*)frameID pictureInPictureChanged:(BOOL)active {
  const BOOL was = self.isInPictureInPicture;
  if (active) {
    [_pictureInPictureFrames addObject:frameID];
    if (_autoEnterPending) {
      _autoEnterPending = NO;
      if (_autoEnterCancelled) {  // the user came back while it was entering
        _autoEnterCancelled = NO;
        [self runInPage:kExitPictureInPictureScript];
      }
    }
  } else {
    [_pictureInPictureFrames removeObject:frameID];
  }
  if (was != self.isInPictureInPicture) {
    [self stateChanged];
  }
}

/// A new document, a crash or a closed browser: no video of the page is in
/// picture-in-picture any more (Chromium closes the window with its document).
- (void)forgetPictureInPicture {
  if (_pictureInPictureFrames.count > 0) {
    [_pictureInPictureFrames removeAllObjects];
    [self stateChanged];
  }
}

- (void)checkPlayingMedia:(void (^)(BOOL))completion {
  if (!_browser || _closing) {
    completion(NO);
    return;
  }
  if (_mediaCheck) {
    _mediaCheck(NO);  // a newer question replaces it
  }
  _mediaCheck = [completion copy];
  void (^asked)(BOOL) = _mediaCheck;
  std::vector<CefString> frames;
  _browser->GetFrameIdentifiers(frames);
  for (const CefString& identifier : frames) {
    if (CefRefPtr<CefFrame> frame = _browser->GetFrameByIdentifier(identifier)) {
      frame->SendProcessMessage(PID_RENDERER, CefProcessMessage::Create(UB_MEDIA_QUERY_MESSAGE));
    }
  }
  __weak UBTab* weakSelf = self;
  dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC / 2), dispatch_get_main_queue(), ^{
    UBTab* tab = weakSelf;
    if (tab && tab->_mediaCheck == asked) {
      tab->_mediaCheck = nil;
      asked(NO);
    }
  });
}

- (void)framePlaysMedia {
  void (^completion)(BOOL) = _mediaCheck;
  _mediaCheck = nil;
  if (completion) {
    completion(YES);
  }
}

- (void)loginEvent:(NSString*)kind
               url:(NSString*)url
           frameID:(NSString*)frameID
         mainFrame:(BOOL)mainFrame
          username:(NSString*)username
          password:(NSString*)password
              rect:(NSRect)rect
        pixelRatio:(double)pixelRatio {
  NSDictionary<NSString*, NSNumber*>* kinds = @{
    @"focus" : @(UBLoginEventFieldFocused),
    @"blur" : @(UBLoginEventFieldLeft),
    @"username" : @(UBLoginEventUsernameSubmitted),
    @"submit" : @(UBLoginEventSubmitted),
    @"gone" : @(UBLoginEventFormGone),
    @"page" : @(UBLoginEventPageSettled),
  };
  id<UBTabDelegate> delegate = self.delegate;
  NSNumber* known = kinds[kind];
  if (!known || (known.integerValue == UBLoginEventPageSettled && !mainFrame) ||
      ![delegate respondsToSelector:@selector(tab:loginEvent:)]) {
    return;
  }
  UBLoginEvent* event = [[UBLoginEvent alloc] init];
  event.kind = (UBLoginEventKind)known.integerValue;
  event.url = url;
  event.frameID = frameID;
  event.isMainFrame = mainFrame;
  event.username = username;
  event.password = password;
  event.showsPassword = event.kind == UBLoginEventPageSettled && NSWidth(rect) > 0;
  // CSS pixels → points (page zoom), top-left → bottom-left origin.
  const double screen = _view.window.backingScaleFactor > 0 ? _view.window.backingScaleFactor : 1;
  const double scale = pixelRatio > 0 ? pixelRatio / screen : 1;
  event.fieldRect = NSMakeRect(NSMinX(rect) * scale, NSHeight(_view.bounds) - NSMaxY(rect) * scale,
                               NSWidth(rect) * scale, NSHeight(rect) * scale);
  [delegate tab:self loginEvent:event];
}

- (void)clickPageAtPoint:(NSPoint)point {
  if (!_browser) {
    return;
  }
  CefMouseEvent event;
  event.x = (int)point.x;
  event.y = (int)point.y;
  _browser->GetHost()->SendMouseClickEvent(event, MBT_LEFT, false, 1);
  _browser->GetHost()->SendMouseClickEvent(event, MBT_LEFT, true, 1);
}

- (void)requestPermission:(UBPermissionRequest*)request {
  id<UBTabDelegate> delegate = self.delegate;
  if (![delegate respondsToSelector:@selector(tab:requestsPermission:)]) {
    [request answer:UBPermissionAnswerDismiss];
    return;
  }
  if (request.promptID != 0) {
    if (!_permissionPrompts) _permissionPrompts = [NSMutableDictionary dictionary];
    _permissionPrompts[@(request.promptID)] = request;
  }
  [delegate tab:self requestsPermission:request];
}

- (void)permissionPromptEnded:(uint64_t)promptID {
  UBPermissionRequest* request = _permissionPrompts[@(promptID)];
  [_permissionPrompts removeObjectForKey:@(promptID)];
  id<UBTabDelegate> delegate = self.delegate;
  if (request && !request.isAnswered && [delegate respondsToSelector:@selector(tab:permissionRequestEnded:)]) {
    [delegate tab:self permissionRequestEnded:request];
  }
}

- (void)pageNotification:(NSString*)what
                     url:(NSString*)url
                 frameID:(NSString*)frameID
                  number:(int)number
                   title:(NSString*)title
                    body:(NSString*)body
                     tag:(NSString*)tag
                  silent:(BOOL)silent {
  id<UBTabDelegate> delegate = self.delegate;
  if (![delegate respondsToSelector:@selector(tab:notification:)]) {
    return;
  }
  UBPageNotification* notification = [[UBPageNotification alloc] init];
  notification.isClose = [what isEqualToString:@"close"];
  notification.url = url;
  notification.frameID = frameID;
  notification.number = number;
  notification.title = title;
  notification.body = body;
  notification.tag = tag;
  notification.silent = silent;
  [delegate tab:self notification:notification];
}

- (void)sendNotificationEvent:(NSString*)event number:(NSInteger)number frameID:(NSString*)frameID {
  CefRefPtr<CefFrame> frame = _browser && !_closing ? _browser->GetFrameByIdentifier(frameID.UTF8String) : nullptr;
  if (!frame || !frame->IsValid()) {
    return;
  }
  CefRefPtr<CefProcessMessage> message = CefProcessMessage::Create(UB_NOTIFICATION_EVENT_MESSAGE);
  message->GetArgumentList()->SetInt(0, (int)number);
  message->GetArgumentList()->SetString(1, event.UTF8String);
  frame->SendProcessMessage(PID_RENDERER, message);
}

- (BOOL)clearStorageForOrigin:(NSString*)origin {
  if (!_browser || _closing) {
    return NO;
  }
  CefRefPtr<CefDictionaryValue> params = CefDictionaryValue::Create();
  params->SetString("origin", origin.UTF8String);
  params->SetString("storageTypes", "all");
  return _browser->GetHost()->ExecuteDevToolsMethod(0, "Storage.clearDataForOrigin", params) != 0;
}

- (UBConnection)connection {
  const std::string url = _browser ? _browser->GetMainFrame()->GetURL().ToString() : std::string();
  if (url.rfind("http://", 0) == 0) {
    return UBConnectionNotSecure;
  }
  CefRefPtr<CefNavigationEntry> entry = url.rfind("https://", 0) == 0 ? _browser->GetHost()->GetVisibleNavigationEntry() : nullptr;
  CefRefPtr<CefSSLStatus> status = entry ? entry->GetSSLStatus() : nullptr;
  if (!status) {
    return UBConnectionNone;
  }
  // The low 16 bits are problems with the certificate; the rest are notes.
  if ((status->GetCertStatus() & 0xFFFF) != 0) {
    return UBConnectionBadCertificate;
  }
  if (!status->IsSecureConnection()) {
    return UBConnectionNotSecure;
  }
  return status->GetContentStatus() == SSL_CONTENT_NORMAL_CONTENT ? UBConnectionSecure : UBConnectionMixed;
}

- (NSString*)certificateIssuer {
  CefRefPtr<CefNavigationEntry> entry = _browser ? _browser->GetHost()->GetVisibleNavigationEntry() : nullptr;
  CefRefPtr<CefSSLStatus> status = entry ? entry->GetSSLStatus() : nullptr;
  CefRefPtr<CefX509Certificate> certificate = status ? status->GetX509Certificate() : nullptr;
  if (!certificate || !certificate->GetIssuer()) {
    return nil;
  }
  std::vector<CefString> names;
  certificate->GetIssuer()->GetOrganizationNames(names);
  const NSString* name = ToNSString(names.empty() ? certificate->GetIssuer()->GetDisplayName() : names[0]);
  return name.length > 0 ? [name copy] : nil;
}

- (NSString*)mainFrameID {
  CefRefPtr<CefFrame> frame = _browser ? _browser->GetMainFrame() : nullptr;
  return frame ? ToNSString(frame->GetIdentifier()) : @"";
}

- (void)fillLoginWithUsername:(NSString*)username
                     password:(NSString*)password
                       origin:(NSString*)origin
                      frameID:(NSString*)frameID {
  if (!_browser || _closing) {
    return;
  }
  CefRefPtr<CefFrame> frame = _browser->GetFrameByIdentifier(frameID.UTF8String);
  if (!frame || !frame->IsValid()) {
    return;
  }
  // Checked again in the renderer (FillLogin), against its document of that moment; here,
  // so the password isn't even sent to a frame that is on another site by now.
  const std::string expected(origin.UTF8String);
  if (expected.empty() || UBLoginOriginOf(frame->GetURL()) != expected) {
    return;
  }
  CefRefPtr<CefProcessMessage> message = CefProcessMessage::Create(UB_LOGIN_FILL_MESSAGE);
  CefRefPtr<CefListValue> list = message->GetArgumentList();
  list->SetString(0, expected);
  list->SetString(1, username.UTF8String);
  list->SetString(2, password.UTF8String);
  frame->SendProcessMessage(PID_RENDERER, message);
}

- (void)rendererProcessChanged:(int)pid {
  _rendererPID = pid;
  [self forgetPictureInPicture];  // sent as each new document starts loading
}

- (void)rendererBecameUnresponsive:(CefRefPtr<CefUnresponsiveProcessCallback>)callback {
  _unresponsive = callback;
  if (!_isUnresponsive) {
    _isUnresponsive = YES;
    [self stateChanged];
  }
}

- (void)rendererBecameResponsive {
  _unresponsive = nullptr;
  if (_isUnresponsive) {
    _isUnresponsive = NO;
    [self stateChanged];
  }
}

- (void)forceQuitRenderer {
  if (_unresponsive) {
    // Chromium's own way: it ends the process and reports it (OnRenderProcessTerminated).
    CefRefPtr<CefUnresponsiveProcessCallback> callback = _unresponsive;
    _unresponsive = nullptr;
    callback->Terminate();
    return;
  }
  // A busy page Chromium has not called hung yet: end its process directly. Chromium
  // sees it go and reports it the same way. Only a renderer this page runs in.
  if (_rendererPID > 0 && _browser) {
    kill(_rendererPID, SIGKILL);
  }
}

- (void)rendererTerminatedWithStatus:(int)status code:(int)code {
  [self protocolReply:nil number:0];
  _terminationStatus = status;
  _terminationCode = code;
  _rendererPID = 0;
  _unresponsive = nullptr;
  _isUnresponsive = NO;
  self.isCrashed = YES;
  self.isLoading = NO;
  [_pictureInPictureFrames removeAllObjects];
  id<UBTabDelegate> delegate = self.delegate;
  if ([delegate respondsToSelector:@selector(tabRendererDidCrash:)]) {
    [delegate tabRendererDidCrash:self];
  }
  [self stateChanged];
}

- (void)faviconURLsChanged:(NSArray<NSString*>*)urls {
  NSString* chosen = nil;
  for (NSString* candidate in urls) {
    if (IsFetchableIconURL(candidate)) {
      chosen = candidate;
      break;
    }
  }
  if (!chosen || !_browser || [chosen isEqualToString:_faviconURL]) {
    return;
  }
  _faviconURL = chosen;
  // 32 px: a 16 pt icon on a Retina display.
  _browser->GetHost()->DownloadImage(chosen.UTF8String, true, 32, false,
                                     new UBFaviconCallback(self));
}

- (void)faviconLoaded:(NSImage*)icon forURL:(NSString*)url {
  if (![url isEqualToString:_faviconURL]) {
    return;  // an icon for a page we have left
  }
  self.favicon = icon;
  [self stateChanged];
}

@end
