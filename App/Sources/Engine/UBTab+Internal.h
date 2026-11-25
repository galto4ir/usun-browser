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
/// CEF is ready to close the browser: detach its view so only this tab goes away.
- (void)browserWillClose;
- (void)browserClosed;
- (void)stateChanged;
@end
