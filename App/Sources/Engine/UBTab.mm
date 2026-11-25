#import "UBTab+Internal.h"
#import "UBDevToolsClient.h"
#import "UBEngine+Internal.h"
#import "UBProfileContext+Internal.h"
#import "UBStrings.h"
#import "UBTabClient.h"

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

/// KVO context for the DevTools window's title.
void* const kDevToolsTitleContext = (void*)&kDevToolsTitleContext;

}  // namespace

@implementation UBTab {
  CefRefPtr<UBTabClient> _client;
  CefRefPtr<CefBrowser> _browser;
  CefRefPtr<UBDevToolsClient> _devTools;  // from the request until OnBeforeClose
  __weak NSWindow* _titledDevToolsWindow;  // whose title this tab observes
  NSString* _pendingURL;
  NSString* _faviconURL;  // icon being shown or downloaded
  BOOL _closing;
}

@synthesize url = _url;

- (instancetype)initWithURL:(NSString*)url profile:(UBProfileContext*)profile {
  if (!(self = [super init])) {
    return nil;
  }
  _view = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 800, 600)];
  _view.autoresizesSubviews = YES;
  _url = [url copy];
  _title = @"";
  _client = new UBTabClient(self);

  CefWindowInfo window_info;
  window_info.SetAsChild((__bridge void*)_view, CefRect(0, 0, 800, 600));
  CefBrowserSettings browser_settings;
  bool created = CefBrowserHost::CreateBrowser(window_info, _client, url.UTF8String,
                                               browser_settings, nullptr,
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

+ (NSString*)devToolsWindowIdentifier {
  return @"dev.usun.browser.devtools";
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

- (NSWindow*)devToolsWindow {
  return _devTools ? _devTools->Window() : nil;
}

- (void)showDevTools {
  [self openDevToolsInspecting:CefPoint()];
}

- (void)inspectElementAtPoint:(NSPoint)point {
  CefPoint at;
  at.Set((int)point.x, (int)point.y);
  [self openDevToolsInspecting:at];
}

- (void)openDevToolsInspecting:(const CefPoint&)point {
  if (!_browser || _closing || UBEngine.isQuitting) {
    return;
  }
  CefRefPtr<CefBrowserHost> host = _browser->GetHost();
  if (_devTools) {
    // Requested before. Once it exists, ShowDevTools focuses it (and inspects `point`),
    // ignoring the window info and client; until then there is nothing to focus.
    if (host->HasDevTools()) {
      host->ShowDevTools(CefWindowInfo(), _devTools, CefBrowserSettings(), point);
    }
    return;
  }
  // Its own client, never UBTabClient: a DevTools browser must not be taken for this
  // tab's browser, nor be cancelled as a popup. No parent view: CEF creates the window.
  _devTools = new UBDevToolsClient(self);
  [UBEngine devToolsDidOpen:_devTools.get()];
  // (CEF 158 gives a parentless DevTools window Chrome style: asking for Alloy only logs
  // "Alloy style is not supported for this browser". It also ignores the bounds, so
  // devToolsCreated sizes and places the window.)
  CefWindowInfo window_info;
  CefString(&window_info.window_name) = self.devToolsTitle.UTF8String;
  host->ShowDevTools(window_info, _devTools, CefBrowserSettings(), point);
}

- (void)closeDevTools {
  if (_browser && _devTools) {
    _browser->GetHost()->CloseDevTools();
  }
}

- (NSString*)devToolsTitle {
  NSString* page = self.title.length > 0 ? self.title : self.url;
  return [NSString stringWithFormat:@"DevTools \u2014 %@", page];
}

- (void)devToolsCreated {
  // The browser's view is put in its window only after OnAfterCreated.
  [self setUpDevToolsWindowAttempt:0];
}

/// Names, titles and places the DevTools window once it exists (it is a Chrome-style
/// window of CEF's own; checks every 50 ms for up to 2 s).
- (void)setUpDevToolsWindowAttempt:(int)attempt {
  if (!self.hasDevTools) {
    return;
  }
  NSWindow* window = self.devToolsWindow;
  if (!window) {
    if (attempt < 40) {
      __weak UBTab* weakSelf = self;
      dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 50 * NSEC_PER_MSEC),
                     dispatch_get_main_queue(), ^{
                       [weakSelf setUpDevToolsWindowAttempt:attempt + 1];
                     });
    }
    return;
  }
  window.identifier = UBTab.devToolsWindowIdentifier;
  window.title = self.devToolsTitle;
  [self observeDevToolsTitle:window];
  // Next to the inspected page's window, like a cascaded document window.
  NSWindow* pageWindow = _view.window;
  if (pageWindow) {
    NSRect frame = NSMakeRect(0, 0, 1000, 700);
    NSRect page = pageWindow.frame;
    frame.origin = NSMakePoint(NSMinX(page) + 40, NSMaxY(page) - 40 - NSHeight(frame));
    NSRect visible = (pageWindow.screen ?: NSScreen.mainScreen).visibleFrame;
    frame.origin.x = MAX(NSMinX(visible), MIN(frame.origin.x, NSMaxX(visible) - NSWidth(frame)));
    frame.origin.y = MAX(NSMinY(visible), MIN(frame.origin.y, NSMaxY(visible) - NSHeight(frame)));
    [window setFrame:frame display:YES];
  } else {
    [window setFrame:NSMakeRect(0, 0, 1000, 700) display:NO];
    [window center];
  }
}

- (void)devToolsClosed:(UBDevToolsClient*)client {
  if (_devTools.get() != client) {
    return;  // an earlier DevTools browser of this tab
  }
  [self stopObservingDevToolsTitle];
  _devTools = nullptr;
}

/// Chromium keeps titling its window after the DevTools page ("DevTools - <url>"), and
/// not only when the DevTools browser reports a title change: put ours back each time.
- (void)observeDevToolsTitle:(NSWindow*)window {
  [self stopObservingDevToolsTitle];
  [window addObserver:self forKeyPath:@"title" options:0 context:kDevToolsTitleContext];
  _titledDevToolsWindow = window;
}

- (void)stopObservingDevToolsTitle {
  NSWindow* window = _titledDevToolsWindow;
  [window removeObserver:self forKeyPath:@"title" context:kDevToolsTitleContext];
  _titledDevToolsWindow = nil;
}

- (void)observeValueForKeyPath:(NSString*)keyPath
                      ofObject:(id)object
                        change:(NSDictionary<NSKeyValueChangeKey, id>*)change
                       context:(void*)context {
  if (context != kDevToolsTitleContext) {
    [super observeValueForKeyPath:keyPath ofObject:object change:change context:context];
    return;
  }
  // Not from inside the setter that is notifying us.
  __weak UBTab* weakSelf = self;
  dispatch_async(dispatch_get_main_queue(), ^{
    [weakSelf updateDevToolsTitle];
  });
}

- (void)dealloc {
  [self stopObservingDevToolsTitle];
}

/// The DevTools window's title follows the page's title.
- (void)updateDevToolsTitle {
  NSWindow* window = self.devToolsWindow;
  NSString* title = self.devToolsTitle;
  if (window && ![window.title isEqualToString:title]) {
    window.title = title;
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
  _browser = nullptr;
  if (_devTools) {
    // Chromium closes the DevTools of a closed page itself; make sure of it. One that
    // was requested but never created will not be now: stop waiting for it.
    if (_devTools->IsOpen()) {
      _devTools->Close();
    } else if (!_devTools->WasCreated()) {
      _devTools->Abandon();
    }
    [self stopObservingDevToolsTitle];
    _devTools = nullptr;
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
  [self stopObservingDevToolsTitle];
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
  [self stateChanged];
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

- (void)rendererTerminated {
  self.isCrashed = YES;
  self.isLoading = NO;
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
