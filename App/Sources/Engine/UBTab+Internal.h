#import "UBTab.h"

#include "include/cef_browser.h"

/// Callbacks from UBTabClient (CEF's UI thread = the main thread).
@interface UBTab ()
@property(nonatomic, readwrite, copy) NSString* url;
@property(nonatomic, readwrite, copy) NSString* title;
@property(nonatomic, readwrite) BOOL isLoading;
@property(nonatomic, readwrite) BOOL canGoBack;
@property(nonatomic, readwrite) BOOL canGoForward;

- (void)browserCreated:(CefRefPtr<CefBrowser>)browser;
- (void)browserClosed;
/// Called by UBEngine just before CefShutdown for a tab whose browser never reported
/// closing: drops the CEF objects so nothing is released after libcef is torn down.
- (void)releaseEngineObjects;
- (void)stateChanged;
@end
