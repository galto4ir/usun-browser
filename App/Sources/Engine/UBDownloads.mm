#import "UBDownloads+Internal.h"
#import "UBEngine+Internal.h"
#import "UBStrings.h"
#import "UBTab+Internal.h"

#include <map>

@interface UBDownloadItem ()
@property(nonatomic, readwrite) uint32_t identifier;
@property(nonatomic, readwrite, copy) NSString* path;
@property(nonatomic, readwrite, copy) NSString* url;
@property(nonatomic, readwrite, copy) NSString* originalURL;
@property(nonatomic, readwrite) int64_t receivedBytes;
@property(nonatomic, readwrite) int64_t totalBytes;
@property(nonatomic, readwrite) int64_t speed;
@property(nonatomic, readwrite) int percent;
@property(nonatomic, readwrite) UBDownloadState state;
@property(nonatomic, readwrite, getter=isIncognito) BOOL incognito;
@end

@implementation UBDownloadItem
@end

namespace {
struct Entry {
  CefRefPtr<CefDownloadItemCallback> callback;
  __weak UBTab* tab = nil;
  NSString* path = nil;  // where it is saved, as chosen when it started
  UBDownloadItem* last = nil;  // as last reported
  UBDownloadState state = UBDownloadStateInProgress;
  bool incognito = false;
};
std::map<uint32_t, Entry> g_entries;

bool IsActive(UBDownloadState state) {
  return state == UBDownloadStateInProgress || state == UBDownloadStatePaused;
}

UBTab* TabForBrowser(CefRefPtr<CefBrowser> browser);

class UBDownloadHandler : public CefDownloadHandler {
 public:
  bool CanDownload(CefRefPtr<CefBrowser> browser,
                   const CefString& url,
                   const CefString& request_method) override {
    return true;
  }

  bool OnBeforeDownload(CefRefPtr<CefBrowser> browser,
                        CefRefPtr<CefDownloadItem> download_item,
                        const CefString& suggested_name,
                        CefRefPtr<CefBeforeDownloadCallback> callback) override {
    NSString* name = ToNSString(suggested_name);
    if (name.length == 0) {
      name = @"download";
    }
    NSString* path = [UBDownloads.shared.delegate pathForDownloadWithSuggestedName:name];
    if (path == nil) {
      return true;  // the callback is dropped unexecuted: Chromium cancels the download
    }
    Entry& entry = g_entries[download_item->GetId()];
    entry.tab = TabForBrowser(browser);
    entry.path = path;
    // Only a context in memory has no cache path (UBProfileContext).
    entry.incognito = browser->GetHost()->GetRequestContext()->GetCachePath().empty();
    callback->Continue(path.UTF8String, false);
    return true;
  }

  void OnDownloadUpdated(CefRefPtr<CefBrowser> browser,
                         CefRefPtr<CefDownloadItem> download_item,
                         CefRefPtr<CefDownloadItemCallback> callback) override {
    const uint32_t identifier = download_item->GetId();
    auto found = g_entries.find(identifier);
    // Before OnBeforeDownload chose a path, or after cancel:.
    if (found == g_entries.end()) {
      return;
    }
    // Chromium has no path yet, or no longer: it forgets the path of a download it cancelled
    // or gave up, and that news must get through.
    const bool ended = download_item->IsCanceled() || download_item->IsInterrupted();
    if (download_item->GetFullPath().empty() && !ended) {
      return;
    }
    UBDownloadItem* item = [[UBDownloadItem alloc] init];
    item.identifier = identifier;
    item.path = found->second.path;
    item.incognito = found->second.incognito;
    item.url = ToNSString(download_item->GetURL());
    item.originalURL = ToNSString(download_item->GetOriginalUrl());
    item.receivedBytes = download_item->GetReceivedBytes();
    item.totalBytes = download_item->GetTotalBytes();
    item.speed = download_item->GetCurrentSpeed();
    item.percent = download_item->GetPercentComplete();
    if (download_item->IsComplete()) {
      item.state = UBDownloadStateComplete;
    } else if (download_item->IsCanceled()) {
      item.state = UBDownloadStateCancelled;
    } else if (download_item->IsInterrupted()) {
      item.state = UBDownloadStateFailed;
    } else if (download_item->IsPaused()) {
      item.state = UBDownloadStatePaused;
    } else {
      item.state = UBDownloadStateInProgress;
    }
    Entry& entry = found->second;
    entry.state = item.state;
    entry.last = item;
    if (IsActive(item.state)) {
      entry.callback = callback;
    } else {
      entry.callback = nullptr;  // finished: nothing to pause or cancel any more
    }
    [UBDownloads.shared.delegate downloadDidUpdate:item];
  }

 private:
  IMPLEMENT_REFCOUNTING(UBDownloadHandler);
};

CefRefPtr<UBDownloadHandler> g_handler;
}  // namespace

CefRefPtr<CefDownloadHandler> UBSharedDownloadHandler() {
  if (!g_handler) {
    g_handler = new UBDownloadHandler();
  }
  return g_handler;
}

@implementation UBDownloads

+ (UBDownloads*)shared {
  static UBDownloads* shared;
  static dispatch_once_t once;
  dispatch_once(&once, ^{
    shared = [[UBDownloads alloc] initPrivate];
  });
  return shared;
}

- (instancetype)initPrivate {
  return [super init];
}

- (CefRefPtr<CefDownloadItemCallback>)callbackFor:(uint32_t)identifier {
  auto found = g_entries.find(identifier);
  return found == g_entries.end() ? nullptr : found->second.callback;
}

- (void)pause:(uint32_t)identifier {
  if (auto callback = [self callbackFor:identifier]) callback->Pause();
}

- (void)resume:(uint32_t)identifier {
  if (auto callback = [self callbackFor:identifier]) callback->Resume();
}

- (void)cancel:(uint32_t)identifier {
  // Forgotten first: updates still on their way don't bring it back.
  auto callback = [self callbackFor:identifier];
  g_entries.erase(identifier);
  if (callback) callback->Cancel();
}

- (BOOL)retry:(uint32_t)identifier url:(NSString*)url {
  auto found = g_entries.find(identifier);
  UBTab* tab = found == g_entries.end() ? nil : found->second.tab;
  if (tab == nil || tab.isClosed) {
    return NO;
  }
  g_entries.erase(identifier);
  [tab startDownloadOfURL:url];
  return YES;
}

- (NSInteger)activeCount {
  NSInteger count = 0;
  for (const auto& [identifier, entry] : g_entries) {
    if (IsActive(entry.state)) count++;
  }
  return count;
}

- (BOOL)isDownloadingFromTab:(UBTab*)tab {
  for (const auto& [identifier, entry] : g_entries) {
    if (IsActive(entry.state) && entry.tab == tab) return YES;
  }
  return NO;
}

- (void)tabClosed:(UBTab*)tab {
  NSMutableArray<UBDownloadItem*>* stopped = [NSMutableArray array];
  for (auto& [identifier, entry] : g_entries) {
    if (!IsActive(entry.state) || entry.tab != tab) continue;
    entry.state = UBDownloadStateFailed;
    entry.callback = nullptr;
    if (entry.last) {
      entry.last.state = UBDownloadStateFailed;
      [stopped addObject:entry.last];
    }
  }
  for (UBDownloadItem* item in stopped) {
    [self.delegate downloadDidUpdate:item];
  }
}

- (void)cancelAll {
  for (auto& [identifier, entry] : g_entries) {
    if (IsActive(entry.state) && entry.callback) entry.callback->Cancel();
  }
}

- (void)releaseEngineObjects {
  g_entries.clear();
  g_handler = nullptr;
}

@end

namespace {
UBTab* TabForBrowser(CefRefPtr<CefBrowser> browser) {
  return [UBEngine tabForBrowserID:browser->GetIdentifier()];
}
}  // namespace
