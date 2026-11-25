#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// Owns Chromium Embedded Framework for the whole app.
/// Call order: loadLibrary → (create UBApplication) → start… → runMessageLoop → shutdown.
@interface UBEngine : NSObject

/// Loads Chromium Embedded Framework from the app bundle. Call this first.
+ (BOOL)loadLibrary;

/// Initializes CEF with every profile stored under `rootCachePath`.
/// `onReady` runs on the main thread once CEF's browser context is ready; create tabs only after it.
+ (BOOL)startWithRootCachePath:(NSString*)rootCachePath
                       logFile:(NSString*)logFile
                       onReady:(void (^)(void))onReady;

/// Runs the CEF + AppKit event loop until quit.
+ (void)runMessageLoop;

/// Closes every open tab, then ends the message loop once all are closed.
+ (void)closeAllTabsAndQuit;

/// Shuts CEF down. Call after runMessageLoop returns.
+ (void)shutdown;

@end

NS_ASSUME_NONNULL_END
