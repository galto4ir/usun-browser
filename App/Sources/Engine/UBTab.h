#import <AppKit/AppKit.h>

@class UBProfileContext;
@class UBTab;

NS_ASSUME_NONNULL_BEGIN

@protocol UBTabDelegate <NSObject>
/// Called on the main thread whenever url, title, loading, history, favicon or crash
/// state changes.
- (void)tabDidChangeState:(UBTab*)tab;
@optional
/// Called on the main thread once the browser has closed, for any reason (tab closed,
/// app quitting, or Chromium closing it). The tab is dead afterwards.
- (void)tabDidClose:(UBTab*)tab;
/// The user asked the page to open `url` in a new tab: a target=_blank link, ⌘-click,
/// middle-click, or window.open right after a click. Only http, https and about:blank
/// URLs arrive here; popups without a user gesture are blocked. `background` is YES for
/// ⌘-click and middle-click. If this is not implemented, the URL loads in this tab.
- (void)tab:(UBTab*)tab wantsNewTabWithURL:(NSString*)url background:(BOOL)background;
/// The page's renderer process ended unexpectedly (crash, killed, out of memory).
/// `isCrashed` stays YES until `reload` brings the page back.
- (void)tabRendererDidCrash:(UBTab*)tab;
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
/// The page's icon, or nil until the page has one.
@property(nonatomic, readonly, nullable) NSImage* favicon;
/// YES after the renderer crashed, until the next reload.
@property(nonatomic, readonly) BOOL isCrashed;

- (void)loadURL:(NSString*)url;
- (void)goBack;
- (void)goForward;
/// Reloads the page; also brings back a crashed page.
- (void)reload;
- (void)stopLoading;
/// Asks the page to close. It may show a "Leave site?" dialog and stay open; if it does
/// close, the delegate gets tabDidClose:. Use this when the user closes a tab.
- (void)requestClose;
/// Closes the browser without asking the page (window closing, quit, archiving).
/// Safe to call more than once.
- (void)close;
/// Background tabs should be hidden: Chromium then stops painting and throttles them.
- (void)setHidden:(BOOL)hidden;
/// Gives keyboard focus to the page, e.g. after the user typed an address.
- (void)focusPage;
- (void)zoomIn;
- (void)zoomOut;
- (void)resetZoom;

@end

NS_ASSUME_NONNULL_END
