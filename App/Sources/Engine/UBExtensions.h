#import <Cocoa/Cocoa.h>

#import "UBProfileContext.h"
#import "UBTab.h"

NS_ASSUME_NONNULL_BEGIN

@interface UBProfileContext (Extensions)
/// Chromium's `extensions.settings` preference as JSON (see ExtensionCatalog).
@property(nonatomic, readonly) NSData* extensionSettings;
@end

/// Chrome's own window for the parts of extensions that only work there: the Web Store
/// (its "Add to Chrome", with Chrome's question) and chrome://extensions. Any other website
/// it would open goes to `openURL` instead.
@interface UBExtensionWindow : NSObject
+ (void)showURL:(NSString*)url
        profile:(UBProfileContext*)profile
        openURL:(void (^)(NSString* url))openURL;
/// How many of its pages are open (smoke tests), and their titles.
@property(class, nonatomic, readonly) NSArray<NSString*>* openTitles;
/// Closes them all (quitting); whether one is open or opening; drops what is left before
/// CefShutdown.
+ (void)closeAll;
@property(class, nonatomic, readonly) BOOL isAnyOpen;
+ (void)releaseEngineObjects;
@end

/// An extension's popup: a tab whose extension knows `page` as the active tab.
@interface UBExtensionPopup : UBTab
/// `url` is the popup's chrome-extension: address. It loads once the extension's service
/// worker has been told of the tab as well.
- (instancetype)initWithPopupURL:(NSString*)url page:(UBTab*)page profile:(UBProfileContext*)profile;
/// The size its content wants (Chrome's limits: 25 to 800 × 600).
@property(nonatomic, copy, nullable) void (^onSize)(NSSize size);
@end

NS_ASSUME_NONNULL_END
