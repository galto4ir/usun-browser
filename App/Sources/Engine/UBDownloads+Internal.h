#import "UBDownloads.h"

#include "include/cef_download_handler.h"

@class UBTab;

/// The one download handler every UBTabClient returns. Chromium calls it on the UI (main) thread.
CefRefPtr<CefDownloadHandler> UBSharedDownloadHandler();

@interface UBDownloads ()
/// Drops every CEF callback it holds (before CefShutdown).
- (void)releaseEngineObjects;
/// `tab`'s browser is gone, and Chromium stopped its downloads without a word: they failed.
- (void)tabClosed:(UBTab*)tab;
@end
