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

/// Where a tab's DevTools are: docked inside the browser window on one side of the page,
/// or in a window of their own. The same four states as DevTools' own "Dock side" menu.
typedef NS_ENUM(NSInteger, UBDevToolsDock) {
  UBDevToolsDockRight,
  UBDevToolsDockBottom,
  UBDevToolsDockLeft,
  UBDevToolsDockUndocked,
};

/// What a page's login form did (the password manager). `password` is a secret: never log it.
typedef NS_ENUM(NSInteger, UBLoginEventKind) {
  /// An empty username or password field got the keyboard; `fieldRect` is where it is.
  UBLoginEventFieldFocused,
  /// That field lost it, was typed in, or moved.
  UBLoginEventFieldLeft,
  /// A form with only a username was sent (the first step of two).
  UBLoginEventUsernameSubmitted,
  /// A form with a password was sent.
  UBLoginEventSubmitted,
  /// The sent form's password field went away without a new page: the login worked.
  UBLoginEventFormGone,
  /// The main page has settled; `showsPassword` says whether it asks for a password.
  UBLoginEventPageSettled,
};

@interface UBLoginEvent : NSObject
@property(nonatomic, readonly) UBLoginEventKind kind;
/// The address of the frame it happened in (from the engine, not from the page).
@property(nonatomic, readonly, copy) NSString* url;
/// The frame, for fillLoginWithUsername:….
@property(nonatomic, readonly, copy) NSString* frameID;
@property(nonatomic, readonly) BOOL isMainFrame;
@property(nonatomic, readonly, copy) NSString* username;
@property(nonatomic, readonly, copy) NSString* password;
/// The field in the tab's `view`, in its coordinates (bottom-left origin). For a frame
/// inside the page only the size is right.
@property(nonatomic, readonly) NSRect fieldRect;
@property(nonatomic, readonly) BOOL showsPassword;
@end

typedef NS_OPTIONS(NSUInteger, UBPermissionKind) {
  UBPermissionKindNotifications = 1 << 0,
  UBPermissionKindCamera = 1 << 1,
  UBPermissionKindMicrophone = 1 << 2,
  UBPermissionKindLocation = 1 << 3,
  UBPermissionKindClipboard = 1 << 4,
};

typedef NS_ENUM(NSInteger, UBPermissionAnswer) {
  UBPermissionAnswerAllow,
  UBPermissionAnswerDeny,
  /// Not now: the page may ask again.
  UBPermissionAnswerDismiss,
};

/// A page asks to use something. It waits for one `answer:`; released without one, it is
/// dismissed.
@interface UBPermissionRequest : NSObject
@property(nonatomic, readonly) UBPermissionKind kinds;
/// The address of the site that asks (from the engine).
@property(nonatomic, readonly, copy) NSString* origin;
@property(nonatomic, readonly) BOOL isAnswered;
- (void)answer:(UBPermissionAnswer)answer;
- (instancetype)init NS_UNAVAILABLE;
@end

/// A page's `new Notification(…)`, or its close().
@interface UBPageNotification : NSObject
@property(nonatomic, readonly) BOOL isClose;
/// The address of its frame (from the engine), and the frame for sendNotificationEvent:….
@property(nonatomic, readonly, copy) NSString* url;
@property(nonatomic, readonly, copy) NSString* frameID;
@property(nonatomic, readonly) NSInteger number;
@property(nonatomic, readonly, copy) NSString* title;
@property(nonatomic, readonly, copy) NSString* body;
@property(nonatomic, readonly, copy) NSString* tag;
@property(nonatomic, readonly) BOOL silent;
@end

typedef NS_ENUM(NSInteger, UBMediaKind) {
  UBMediaKindNone,
  UBMediaKindImage,
  UBMediaKindVideo,
  UBMediaKindAudio,
};

/// What was right-clicked in the page ("" for what isn't there).
@interface UBPageMenuTarget : NSObject
@property(nonatomic, readonly, copy) NSString* pageURL;
@property(nonatomic, readonly, copy) NSString* linkURL;
@property(nonatomic, readonly, copy) NSString* mediaURL;
@property(nonatomic, readonly) UBMediaKind media;
@property(nonatomic, readonly, copy) NSString* selection;
@end

/// An item the app adds to the page's right-click menu; one without an action is a separator.
@interface UBPageMenuItem : NSObject
@property(nonatomic, readonly, copy) NSString* title;
@property(nonatomic, readonly, copy, nullable) void (^action)(void);
/// Goes right after Copy instead of on top.
@property(nonatomic, readonly) BOOL followsCopy;
- (instancetype)initWithTitle:(NSString*)title
                  followsCopy:(BOOL)followsCopy
                       action:(nullable void (^)(void))action NS_DESIGNATED_INITIALIZER;
- (instancetype)init NS_UNAVAILABLE;
@end

typedef NS_ENUM(NSInteger, UBConnection) {
  /// Not a web page, or nothing loaded.
  UBConnectionNone,
  UBConnectionSecure,
  /// Encrypted, but parts of the page came unencrypted.
  UBConnectionMixed,
  UBConnectionNotSecure,
  /// The certificate has a problem.
  UBConnectionBadCertificate,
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
/// The user chose "back to tab" in the picture-in-picture window: show this tab (its
/// window, Profile and the tab itself).
- (void)tabWantsToBeShown:(UBTab*)tab;
/// The page's renderer process ended unexpectedly (crash, killed, out of memory).
/// `isCrashed` stays YES until the next reload or navigation (loadURL, back, forward).
- (void)tabRendererDidCrash:(UBTab*)tab;
/// DevTools were requested, opened, moved, resized inside (`devToolsInspectedPageBounds`)
/// or closed: lay out `dockedDevToolsView` and the page (or remove it when it is nil). The view must be placed in the tab's window while the tab
/// is shown, and taken out with the tab's view when it is not.
- (void)tabDevToolsDidChange:(UBTab*)tab;
/// The user moved DevTools from inside DevTools (its "Dock side" buttons or its own
/// ⇧⌘D). The tab has moved them already (tabDevToolsDidChange: follows); remember the
/// choice for the next time DevTools opens.
- (void)tab:(UBTab*)tab devToolsDidMoveTo:(UBDevToolsDock)dock;
/// The main frame committed `url` (a navigation, a redirect's final address, a fragment
/// or pushState change). Called before tabDidChangeState: for the same change. `url` is
/// the tab's `url` from now on; the initially requested URL is not reported until it
/// commits, so a redirected request only reports where it ended up.
- (void)tab:(UBTab*)tab didCommitURL:(NSString*)url;
/// Something happened with a login form in the page (http and https frames only).
- (void)tab:(UBTab*)tab loginEvent:(UBLoginEvent*)event;
/// Matches of findText: so far, and the highlighted one (from 1; 0: not known yet, or none).
/// Called several times for one search; `isFinal` is YES for the last.
- (void)tab:(UBTab*)tab foundMatch:(NSInteger)active of:(NSInteger)count isFinal:(BOOL)isFinal;
/// The page asks for a permission; answer the request now or later.
- (void)tab:(UBTab*)tab requestsPermission:(UBPermissionRequest*)request;
/// That request needs no answer any more (its page went away).
- (void)tab:(UBTab*)tab permissionRequestEnded:(UBPermissionRequest*)request;
- (void)tab:(UBTab*)tab notification:(UBPageNotification*)notification;
/// The page goes to an address that isn't a web page but another app's ("macappstore://…").
/// The page stays; ask the user, then open it. `requester`: the address of the frame that
/// asked, "" if it isn't known.
- (void)tab:(UBTab*)tab wantsExternalURL:(NSString*)url userGesture:(BOOL)userGesture requester:(NSString*)requester;
/// The page was right-clicked: the app's own items for its menu. The chosen one's action
/// runs on the main thread, outside Chromium's call.
- (NSArray<UBPageMenuItem*>*)tab:(UBTab*)tab menuItemsForTarget:(UBPageMenuTarget*)target;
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
/// Why the renderer last ended: CEF's cef_termination_status_t (TS_PROCESS_CRASHED is 2)
/// and its exit code or signal. Valid once `isCrashed` turned YES.
@property(nonatomic, readonly) int terminationStatus;
@property(nonatomic, readonly) int terminationCode;
/// Requests the ad and tracker blocker cancelled on this page, since the address last
/// changed (a same-page history.pushState also resets it).
@property(nonatomic, readonly) NSInteger blockedCount;
/// The id of the renderer process the page runs in (0 before it has loaded, after a crash
/// and once closed). Tabs of the same site may share one.
@property(nonatomic, readonly) int rendererPID;
/// YES while the page's renderer has not handled input for 15 seconds or more (Chromium's
/// hang monitor), until it does again or ends. The delegate gets tabDidChangeState:.
@property(nonatomic, readonly) BOOL isUnresponsive;
/// The main frame's last load: its HTTP status (200, 404…), a negative Chromium net
/// error (-105 name not resolved…) when it failed, or 0 while loading or before any load.
@property(nonatomic, readonly) NSInteger mainFrameStatus;

/// Ends the page's renderer process at once, like Force Quit (a frozen page included).
/// The page shows as crashed (tabRendererDidCrash:) until it is reloaded. Every tab in
/// the same renderer process (`rendererPID`) ends with it. Does nothing without one.
- (void)forceQuitRenderer;

/// Asks every frame of the page whether audio or video is playing with sound, and calls
/// `completion` on the main thread once one says so or after half a second (NO if no
/// frame answered, or the page has no browser).
- (void)checkPlayingMedia:(void (^)(BOOL playing))completion;

/// One of the page's videos is in the picture-in-picture window (any frame's; sent there
/// by enterPictureInPicture or by the page or the user). stateChanged follows each change.
@property(nonatomic, readonly) BOOL isInPictureInPicture;

/// Automatic picture-in-picture: the page's largest playing video with sound (at least
/// 200×120 points, not marked disablePictureInPicture) goes to Chromium's picture-in-picture
/// window. Run as if the user had clicked (DevTools Runtime.evaluate with userGesture),
/// which requestPictureInPicture() needs. Does nothing when no video qualifies or one is
/// already in picture-in-picture.
- (void)enterPictureInPicture;

/// Brings the page's video back from picture-in-picture (it goes on playing in the page).
- (void)exitPictureInPicture;

/// Closes the picture-in-picture window and pauses its video, like the window's own close
/// button.
- (void)closePictureInPicture;

/// How the shown page came over the network, and who issued its certificate (or nil).
@property(nonatomic, readonly) UBConnection connection;
@property(nonatomic, readonly, copy, nullable) NSString* certificateIssuer;

/// Tells the page about its notification `number`: "show", "click", "close" or "error".
- (void)sendNotificationEvent:(NSString*)event number:(NSInteger)number frameID:(NSString*)frameID;

/// Deletes what `origin` stored in this profile (local storage, databases, caches, service
/// workers). Its cookies: UBProfileContext. False if there is no page to ask through.
- (BOOL)clearStorageForOrigin:(NSString*)origin;

/// The main frame's id ("" without a page). For tests.
@property(nonatomic, readonly, copy) NSString* mainFrameID;

/// Clicks the page at `point` (its own coordinates, top-left origin) as the mouse would.
/// For tests: the window may be in the background.
- (void)clickPageAtPoint:(NSPoint)point;

/// Right-clicks the page at `point` and gives its menu's titles ("-" for a separator)
/// without showing it. For tests.
- (void)readMenuAtPoint:(NSPoint)point completion:(void (^)(NSArray<NSString*>* titles))completion;

/// Puts the picture at `url` (as the page has it) on the clipboard.
- (void)copyImageAtURL:(NSString*)url;

/// Fills a saved login into the login form of frame `frameID` (UBLoginEvent). Nothing is
/// filled unless the frame shows `origin` ("https://example.com") right then: checked here
/// and again in the page's process.
- (void)fillLoginWithUsername:(NSString*)username
                     password:(NSString*)password
                       origin:(NSString*)origin
                      frameID:(NSString*)frameID;

/// loadURL, goBack and goForward also clear `isCrashed`: the page loads in a new renderer.
- (void)loadURL:(NSString*)url;
- (void)goBack;
- (void)goForward;
/// Reloads the page; also brings back a crashed page.
- (void)reload;
- (void)stopLoading;
/// Downloads `url` (to where UBDownloads' delegate says), as if a link to it was clicked.
- (void)startDownloadOfURL:(NSString*)url;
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

/// Highlights `text` in the page (any case) and goes to the first match; for the same text
/// again, to the next one or the previous one. The answers come to tab:foundMatch:….
- (void)findText:(NSString*)text forward:(BOOL)forward;
/// Removes the highlights.
- (void)stopFinding;

#pragma mark Screenshots

/// The whole page's size, scrolled-out parts included, in the points it is shown at (page
/// zoom counted in). NSZeroSize if the page doesn't say.
- (void)measurePage:(void (^)(NSSize size))completion;
/// A picture of what the tab shows of its page, in the screen's pixels; nil if Chromium
/// couldn't take it, or the page went away or didn't answer.
- (void)captureVisiblePage:(void (^)(CGImageRef _Nullable image))completion;
/// The same of `rect` of the whole page (measurePage:'s points, from its top left), scrolled
/// into view or not. `scale` 1 is the screen's sharpness.
- (void)capturePageRect:(NSRect)rect
                  scale:(double)scale
             completion:(void (^)(CGImageRef _Nullable image))completion;
/// Scrolls the page to `position` (its own pixels) at once; `completion` gets where it was,
/// once the page has drawn itself there.
- (void)scrollPageTo:(NSPoint)position completion:(void (^)(NSPoint previous))completion;
/// Scrolls down from `top` (the page's own pixels) a few windowfuls, stopping at each, so the
/// page loads and shows what it keeps until it is scrolled to. `completion` gets where to go
/// on from; negative at the page's end, or if the page doesn't answer.
- (void)revealPageFrom:(double)top completion:(void (^)(double next))completion;
/// Waits (3 seconds at most) until the page's images are loaded and its animations over, but
/// for the endless ones.
- (void)settlePage:(void (^)(void))completion;

#pragma mark DevTools

/// The `identifier` of every undocked DevTools window.
@property(class, nonatomic, readonly, copy) NSString* devToolsWindowIdentifier;
/// Where showDevTools and Inspect open DevTools (the app's remembered choice).
@property(class, nonatomic) UBDevToolsDock defaultDevToolsDock;
/// YES while this tab's DevTools browser exists (from its creation until it closed).
@property(nonatomic, readonly) BOOL hasDevTools;
/// Where this tab's DevTools are (meaningful while they are requested or open).
@property(nonatomic, readonly) UBDevToolsDock devToolsDock;
/// The view to put under the page while DevTools are docked (from the request until
/// they close or undock); nil otherwise. It holds the DevTools browser and fills whatever
/// frame it gets. Docked DevTools cover the whole tab area, as in Chrome: give this view
/// all of it, and put the page above it at `devToolsInspectedPageBounds`.
@property(nonatomic, readonly, nullable) NSView* dockedDevToolsView;
/// Where docked DevTools left room for the page, in `dockedDevToolsView`'s coordinates
/// with a top-left origin (DevTools' own panels and splitter take the rest). NSZeroRect
/// until DevTools have said so, and after they close or undock: the page then keeps the
/// whole area. tabDevToolsDidChange: follows every change.
@property(nonatomic, readonly) NSRect devToolsInspectedPageBounds;
/// This tab's undocked DevTools window while it is shown.
@property(nonatomic, readonly, nullable) NSWindow* devToolsWindow;
/// YES while DevTools is open and stores its data in this tab's profile (the same
/// on-disk request context), as it must. For tests.
@property(nonatomic, readonly) BOOL devToolsSharesProfile;
/// YES once DevTools has loaded and the page answers it over the protocol. For tests.
@property(nonatomic, readonly) BOOL devToolsIsConnected;
/// Picks `dock` inside DevTools, as its own Dock side buttons do. For tests.
- (void)chooseDevToolsDockInFrontend:(UBDevToolsDock)dock;
/// Clicks the close button (✕) docked DevTools show in their toolbar. For tests.
- (void)clickDevToolsCloseButton;
/// Opens DevTools for this page (same profile) at `defaultDevToolsDock`, or focuses them.
/// Does nothing before the browser exists, after it closed, or while the app quits.
- (void)showDevTools;
/// Like showDevTools, and inspects the element at `point` (in the tab view's
/// coordinates, top-left origin, as the context menu reports it).
- (void)inspectElementAtPoint:(NSPoint)point;
/// Moves open DevTools (docked on another side, into their own window or back), without
/// reloading them; DevTools' own Dock side menu shows the new place.
- (void)moveDevToolsTo:(UBDevToolsDock)dock;
/// Closes this tab's DevTools, if any. Closing the tab closes them too.
- (void)closeDevTools;

@end

NS_ASSUME_NONNULL_END
