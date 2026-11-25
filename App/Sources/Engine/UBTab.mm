#import "UBTab+Internal.h"
#import "UBEngine+Internal.h"
#import "UBProfileContext+Internal.h"
#import "UBTabClient.h"

@implementation UBTab {
  CefRefPtr<UBTabClient> _client;
  CefRefPtr<CefBrowser> _browser;
  NSString* _pendingURL;
  BOOL _closing;
}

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
    _browser->GetMainFrame()->LoadURL(url.UTF8String);
  } else {
    _pendingURL = [url copy];
  }
}

- (void)goBack {
  if (_browser) _browser->GoBack();
}

- (void)goForward {
  if (_browser) _browser->GoForward();
}

- (void)reload {
  if (_browser) _browser->Reload();
}

- (void)stopLoading {
  if (_browser) _browser->StopLoad();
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

@end
