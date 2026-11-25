#import "UBTab+Internal.h"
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

}  // namespace

@implementation UBTab {
  CefRefPtr<UBTabClient> _client;
  CefRefPtr<CefBrowser> _browser;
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
  _client = nullptr;
  _isClosed = YES;
  [UBEngine tabDidClose:self];
  id<UBTabDelegate> delegate = self.delegate;
  if ([delegate respondsToSelector:@selector(tabDidClose:)]) {
    [delegate tabDidClose:self];
  }
}

- (void)releaseEngineObjects {
  _browser = nullptr;
  _client = nullptr;
  _closing = YES;
  _isClosed = YES;
}

- (void)stateChanged {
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
