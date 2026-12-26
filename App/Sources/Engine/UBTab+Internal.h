#import "UBTab.h"

#include "include/cef_browser.h"
#include "include/cef_unresponsive_process_callback.h"

class UBDevToolsClient;

NS_ASSUME_NONNULL_BEGIN

/// UBTab's own protocol calls (screenshots) have ids from here on. DevTools open on the page
/// leaves their replies alone: they are megabytes long.
constexpr int kTabMessageIDBase = (1 << 30) + (1 << 29);

/// Callbacks from UBTabClient (CEF's UI thread = the main thread).
@interface UBPermissionRequest ()
- (instancetype)initWithKinds:(UBPermissionKind)kinds
                       origin:(NSString*)origin
                     promptID:(uint64_t)promptID
                       answer:(void (^)(UBPermissionAnswer answer))answer;
@property(nonatomic, readonly) uint64_t promptID;
@end

@interface UBPageMenuTarget ()
- (instancetype)initWithPageURL:(NSString*)pageURL
                        linkURL:(NSString*)linkURL
                       mediaURL:(NSString*)mediaURL
                          media:(UBMediaKind)media
                      selection:(NSString*)selection;
@end

@interface UBTab ()
@property(nonatomic, readwrite, copy) NSString* title;
@property(nonatomic, readwrite) BOOL isLoading;
@property(nonatomic, readwrite) BOOL canGoBack;
@property(nonatomic, readwrite) BOOL canGoForward;
@property(nonatomic, readwrite, nullable) NSImage* favicon;
@property(nonatomic, readwrite) BOOL isCrashed;
@property(nonatomic, readwrite) NSInteger mainFrameStatus;

- (void)browserCreated:(CefRefPtr<CefBrowser>)browser;
/// nullptr before it exists and once it closes.
- (CefRefPtr<CefBrowser>)engineBrowser;
/// Chromium's extension tab id of this tab, once an extension popup has found it (else 0).
@property(nonatomic) int extensionTabID;
/// The main frame finished loading a page; the content asks for a size
/// (CefBrowserHost::SetAutoResizeEnabled). For UBExtensionPopup.
- (void)mainFrameLoaded;
- (void)contentResized:(NSSize)size;
/// An extension's page in this tab opens `url`: a web page, or one of its own.
- (void)extensionPageOpensURL:(NSString*)url;
- (void)browserClosed;
/// The reply to protocol call `number` (its whole message), or nil for every open call: the
/// protocol's agent went away.
- (void)protocolReply:(nullable NSData*)message number:(int)number;
/// Called by UBEngine just before CefShutdown for a tab whose browser never reported
/// closing: drops the CEF objects so nothing is released after libcef is torn down.
- (void)releaseEngineObjects;
- (void)stateChanged;
/// The main frame's URL changed (clears the favicon when the site changes).
- (void)mainFrameURLChanged:(NSString*)url;
/// A user-initiated popup for an allowed URL (already filtered by UBTabClient).
- (void)popupRequestedWithURL:(NSString*)url background:(BOOL)background;
/// `status` is CEF's cef_termination_status_t; `code` the exit code or signal.
- (void)rendererTerminatedWithStatus:(int)status code:(int)code;
/// The hang monitor says the renderer is not responding; `callback` can end it.
- (void)rendererBecameUnresponsive:(CefRefPtr<CefUnresponsiveProcessCallback>)callback;
- (void)rendererBecameResponsive;
/// The page's main frame now runs in renderer process `pid` (sent by the renderer helper).
- (void)rendererProcessChanged:(int)pid;
/// Frame `frameID` says whether its document has a video in picture-in-picture.
- (void)frame:(NSString*)frameID pictureInPictureChanged:(BOOL)active;
/// A video came back from picture-in-picture by "back to tab": the user wants the tab.
- (void)pictureInPictureWantsTab;
/// A frame answered a media query: it plays sound.
- (void)framePlaysMedia;
/// A frame's password manager script reported `kind` (UB_LOGIN_EVENT_MESSAGE). `rect` is in
/// the frame's CSS pixels.
- (void)loginEvent:(NSString*)kind
               url:(NSString*)url
           frameID:(NSString*)frameID
         mainFrame:(BOOL)mainFrame
          username:(NSString*)username
          password:(NSString*)password
              rect:(NSRect)rect
        pixelRatio:(double)pixelRatio;
- (void)requestPermission:(UBPermissionRequest*)request;
/// Chromium ended the prompt itself (the page went away) or it was answered.
- (void)permissionPromptEnded:(uint64_t)promptID;
/// UB_NOTIFICATION_MESSAGE.
- (void)pageNotification:(NSString*)what
                     url:(NSString*)url
                 frameID:(NSString*)frameID
                  number:(int)number
                   title:(NSString*)title
                    body:(NSString*)body
                     tag:(NSString*)tag
                  silent:(BOOL)silent;
- (void)faviconURLsChanged:(NSArray<NSString*>*)urls;
- (void)foundMatch:(NSInteger)active of:(NSInteger)count at:(NSRect)rect isFinal:(BOOL)isFinal;
- (void)faviconLoaded:(NSImage*)icon forURL:(NSString*)url;
- (void)externalURLRequested:(NSString*)url userGesture:(BOOL)userGesture requester:(NSString*)requester;
/// The page's context menu opens: the app's items for it, kept for `chooseMenuItem:`.
- (NSArray<UBPageMenuItem*>*)menuItemsForTarget:(UBPageMenuTarget*)target;
- (void)chooseMenuItem:(NSUInteger)index;
/// Set while a test reads the menu: it gets the titles, and the menu isn't shown.
@property(nonatomic, copy, nullable) void (^menuReader)(NSArray<NSString*>* titles);
/// The page's context menu asked for View Source.
- (void)viewSourceRequested;
/// From UBDevToolsClient: its browser exists now / has closed.
- (void)devToolsCreated;
- (void)devToolsClosed:(UBDevToolsClient*)client;
/// From UBDevToolsClient: the frontend stored a new dock state (its own Dock side menu).
- (void)devToolsFrontendChoseDock:(UBDevToolsDock)dock;
/// From UBDevToolsClient: the frontend says where it left room for the page.
- (void)devToolsInspectedPageBoundsChanged:(NSRect)bounds;
/// The browser's CEF identifier (0 before the browser exists).
- (int)browserIdentifier;
/// From UBEngine: the content blocker cancelled one of this browser's requests, decided
/// for the site `siteKey`. Ignored if that is not the current address's site (a request
/// of the previous page that arrives after the address changed).
- (void)requestWasBlocked:(NSString*)siteKey;
@end

NS_ASSUME_NONNULL_END
