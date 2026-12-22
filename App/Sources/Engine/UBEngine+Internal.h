#import "UBEngine.h"

@class UBTab;
class UBDevToolsClient;

/// Used only by UBTab and UBDevToolsClient to register browsers that are still open.
/// Quitting ends the message loop only when both registries are empty.
@interface UBEngine ()
+ (void)tabDidOpen:(UBTab*)tab;
+ (void)tabDidClose:(UBTab*)tab;
/// A DevTools browser was requested with `client` (it may not exist yet). The engine
/// keeps a reference to the client until devToolsDidClose:. Registering twice is a no-op.
+ (void)devToolsDidOpen:(UBDevToolsClient*)client;
/// That DevTools browser closed, or will never be created. Safe to call more than once.
+ (void)devToolsDidClose:(UBDevToolsClient*)client;
/// One of Chrome's extension windows (UBExtensionWindow) closed a page.
+ (void)extensionWindowDidClose;
/// The content blocker cancelled a request of the browser with this id, decided for the
/// top-page site `siteKey` (UBBlocker::SiteKey) (main thread).
+ (void)requestBlockedForBrowserID:(int)browserID siteKey:(NSString*)siteKey;
/// The open tab whose browser has this CEF id, or nil.
+ (UBTab*)tabForBrowserID:(int)browserID;
@end
