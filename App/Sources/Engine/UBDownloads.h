#import <Foundation/Foundation.h>

@class UBTab;

NS_ASSUME_NONNULL_BEGIN

typedef NS_ENUM(NSInteger, UBDownloadState) {
  UBDownloadStateInProgress,
  UBDownloadStatePaused,
  UBDownloadStateComplete,
  UBDownloadStateCancelled,
  UBDownloadStateFailed,
};

/// One download as last reported by Chromium (a snapshot: a new one comes with each update).
@interface UBDownloadItem : NSObject
@property(nonatomic, readonly) uint32_t identifier;
/// Where the file is saved (its final path, chosen when the download started).
@property(nonatomic, readonly, copy) NSString* path;
/// The address the file came from (after redirects), and the one first asked for.
@property(nonatomic, readonly, copy) NSString* url;
@property(nonatomic, readonly, copy) NSString* originalURL;
@property(nonatomic, readonly) int64_t receivedBytes;
/// 0 when the server didn't say.
@property(nonatomic, readonly) int64_t totalBytes;
/// Bytes per second.
@property(nonatomic, readonly) int64_t speed;
/// 0–100, or -1 when the total is unknown.
@property(nonatomic, readonly) int percent;
@property(nonatomic, readonly) UBDownloadState state;
/// It came from an incognito tab: where from must not be recorded.
@property(nonatomic, readonly, getter=isIncognito) BOOL incognito;
@end

@protocol UBDownloadsDelegate <NSObject>
/// Main thread. Where to save a new download Chromium suggests `suggestedName` for (a full
/// path). Return nil to cancel it.
- (nullable NSString*)pathForDownloadWithSuggestedName:(NSString*)suggestedName;
/// Main thread, after every change of a download (progress included).
- (void)downloadDidUpdate:(UBDownloadItem*)item;
@end

/// Every tab's downloads. Chromium reports them here (UBTabClient's download handler).
@interface UBDownloads : NSObject
@property(class, nonatomic, readonly) UBDownloads* shared;
@property(nonatomic, weak, nullable) id<UBDownloadsDelegate> delegate;
- (instancetype)init NS_UNAVAILABLE;

- (void)pause:(uint32_t)identifier;
- (void)resume:(uint32_t)identifier;
- (void)cancel:(uint32_t)identifier;
/// Starts the download of `url` again from the tab it came from. NO if that tab is gone.
- (BOOL)retry:(uint32_t)identifier url:(NSString*)url;
/// Downloads in progress or paused.
@property(nonatomic, readonly) NSInteger activeCount;
/// Whether `tab` has a download in progress or paused: it ends with the tab's page.
- (BOOL)isDownloadingFromTab:(UBTab*)tab;
/// Cancels every download that hasn't finished (on quit).
- (void)cancelAll;
@end

NS_ASSUME_NONNULL_END
