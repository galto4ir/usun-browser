#import "UBTab+Internal.h"
#import "UBDevToolsClient.h"
#import "UBEngine+Internal.h"
#import "UBProfileContext+Internal.h"
#import "UBStrings.h"
#import "UBTabClient.h"
#import "../../Helper/UBLoginOrigin.h"
#import "../../Helper/UBRendererIPC.h"

#include <signal.h>
#include "UBBlocker.h"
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

@implementation UBTab {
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
  id<UBTabDelegate> delegate = self.delegate;
  if ([delegate respondsToSelector:@selector(tabDidClose:)]) {
    [delegate tabDidClose:self];
  }
}

- (void)releaseEngineObjects {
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
