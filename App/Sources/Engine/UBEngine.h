#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// Owns Chromium Embedded Framework for the whole app.
/// Call order: loadLibrary → (create UBApplication) → start… → runMessageLoop → shutdown.
@interface UBEngine : NSObject

/// Loads Chromium Embedded Framework from the app bundle. Call this first.
+ (BOOL)loadLibrary;

/// Initializes CEF. `rootCachePath` is CEF's root folder: each profile folder must be a
/// direct child of it, and Chromium also keeps its own files there (for example its
/// "Default" profile and "Local State").
/// `onReady` runs on the main thread once CEF's browser context is ready; create tabs only after it.
/// `onRelaunch` runs on the main thread when the app is launched again with the same root
/// while this instance is running (the new launch exits); bring the app forward in it.
/// Returns NO if CEF failed or wants an early exit; check `initializationExitCode` then.
+ (BOOL)startWithRootCachePath:(NSString*)rootCachePath
                       logFile:(NSString*)logFile
                       onReady:(void (^)(void))onReady
                    onRelaunch:(void (^)(void))onRelaunch;

/// CEF's exit code after `start…` returned NO (0 after a successful start).
+ (int)initializationExitCode;

/// YES if `start…` returned NO only because another instance using the same root is
/// already running and was told about this launch (a normal exit, not an error).
+ (BOOL)initializationHandedOffToRunningInstance;

/// Runs the CEF + AppKit event loop until quit.
+ (void)runMessageLoop;

/// Closes every open tab, then ends the message loop once all are closed.
/// If some tab has not closed after 3 seconds, the loop ends anyway.
+ (void)closeAllTabsAndQuit;

/// YES once `closeAllTabsAndQuit` has been called.
@property(class, nonatomic, readonly) BOOL isQuitting;

/// Shuts CEF down. Call after runMessageLoop returns.
+ (void)shutdown;

/// Chromium version this build embeds, e.g. "158.0.8127.18" (for the About window).
@property(class, nonatomic, readonly, copy) NSString* chromiumVersion;

/// CEF version this build embeds, e.g. "158.0.3".
@property(class, nonatomic, readonly, copy) NSString* cefVersion;

@end

NS_ASSUME_NONNULL_END
