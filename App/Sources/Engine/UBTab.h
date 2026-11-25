#import <AppKit/AppKit.h>

@class UBProfileContext;
@class UBTab;

NS_ASSUME_NONNULL_BEGIN

/// Chromium's preset zoom steps (the same ones as Chrome's ⌘+ / ⌘- / ⌘0).
typedef NS_ENUM(NSInteger, UBZoomCommand) {
  UBZoomCommandZoomOut,
  UBZoomCommandResetZoom,
  UBZoomCommandZoomIn,
};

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
/// The user chose View Source in the page's context menu. Open `view-source:` + the
/// tab's URL as a new tab in the same profile (as View > Developer > View Source does).
- (void)tabWantsToViewSource:(UBTab*)tab;
/// The page's renderer process ended unexpectedly (crash, killed, out of memory).
/// `isCrashed` stays YES until the next reload or navigation (loadURL, back, forward).
- (void)tabRendererDidCrash:(UBTab*)tab;
@end

/// One Chromium browser. Put `view` in a window; it fills whatever frame you give it.
/// A background tab is simply a tab whose view is not in a window: windowed browsers have
/// no separate "hidden" switch (CefBrowserHost::WasHidden is for off-screen rendering only).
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
/// YES after the renderer crashed, until the next reload or navigation.
@property(nonatomic, readonly) BOOL isCrashed;

/// loadURL, goBack and goForward also clear `isCrashed`: the page loads in a new renderer.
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
/// Gives keyboard focus to the page, e.g. after the user typed an address.
- (void)focusPage;
/// NO while the browser doesn't exist yet, or when the page is already at that limit
/// (fully zoomed in or out, or already at the default size for UBZoomCommandResetZoom).
- (BOOL)canZoom:(UBZoomCommand)command;
- (void)zoom:(UBZoomCommand)command;

#pragma mark DevTools

/// The `identifier` of every DevTools window (a top-level window CEF owns), set shortly
/// after the window appears, together with its title and position.
@property(class, nonatomic, readonly, copy) NSString* devToolsWindowIdentifier;
/// YES while this tab's DevTools window exists (from its creation until it closed).
@property(nonatomic, readonly) BOOL hasDevTools;
/// YES while DevTools is open and stores its data in this tab's profile (the same
/// on-disk request context), as it must. For tests.
@property(nonatomic, readonly) BOOL devToolsSharesProfile;
/// This tab's DevTools window while it exists.
@property(nonatomic, readonly, nullable) NSWindow* devToolsWindow;
/// Opens DevTools for this page in its own window (same profile), or brings it forward.
/// Does nothing before the browser exists, after it closed, or while the app quits.
- (void)showDevTools;
/// Like showDevTools, and inspects the element at `point` (in the tab view's
/// coordinates, top-left origin, as the context menu reports it).
- (void)inspectElementAtPoint:(NSPoint)point;
/// Closes this tab's DevTools window, if any. Closing the tab closes it too.
- (void)closeDevTools;

@end

NS_ASSUME_NONNULL_END
