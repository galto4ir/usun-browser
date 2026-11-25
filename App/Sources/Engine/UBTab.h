#import <AppKit/AppKit.h>

@class UBProfileContext;
@class UBTab;

NS_ASSUME_NONNULL_BEGIN

@protocol UBTabDelegate <NSObject>
/// Called on the main thread whenever url, title, loading or history state changes.
- (void)tabDidChangeState:(UBTab*)tab;
@optional
/// Called on the main thread once the browser has closed, for any reason (tab closed,
/// app quitting, or Chromium closing it). The tab is dead afterwards.
- (void)tabDidClose:(UBTab*)tab;
@end

/// One Chromium browser. Put `view` in a window; it fills whatever frame you give it.
@interface UBTab : NSObject

- (instancetype)initWithURL:(NSString*)url
                    profile:(UBProfileContext*)profile NS_DESIGNATED_INITIALIZER;
- (instancetype)init NS_UNAVAILABLE;

@property(nonatomic, weak, nullable) id<UBTabDelegate> delegate;
@property(nonatomic, readonly) NSView* view;
@property(nonatomic, readonly, copy) NSString* url;
@property(nonatomic, readonly, copy) NSString* title;
@property(nonatomic, readonly) BOOL isLoading;
@property(nonatomic, readonly) BOOL canGoBack;
@property(nonatomic, readonly) BOOL canGoForward;
/// True once the browser has closed, or if it could not be created at all.
@property(nonatomic, readonly) BOOL isClosed;

- (void)loadURL:(NSString*)url;
- (void)goBack;
- (void)goForward;
- (void)reload;
- (void)stopLoading;
/// Closes the browser. Safe to call more than once.
- (void)close;

@end

NS_ASSUME_NONNULL_END
