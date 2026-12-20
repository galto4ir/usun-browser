#import "UBDownloads.h"

#include "include/cef_download_handler.h"

/// The one download handler every UBTabClient returns. Chromium calls it on the UI (main) thread.
CefRefPtr<CefDownloadHandler> UBSharedDownloadHandler();

@interface UBDownloads ()
/// Drops every CEF callback it holds (before CefShutdown).
- (void)releaseEngineObjects;
@end
