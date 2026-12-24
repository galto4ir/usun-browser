#import <Foundation/Foundation.h>

#import "UBTab.h"

NS_ASSUME_NONNULL_BEGIN

@class UBCookie;

/// One isolated browsing profile: its own cookies, storage, cache and logins.
@interface UBProfileContext : NSObject

/// `cachePath` must be a direct child of the root cache path passed to UBEngine; anywhere
/// else Chromium logs "Cannot create profile" and silently uses an in-memory profile.
/// Its name must not be "Default" (any case): that is Chromium's own profile folder.
/// Returns nil if CEF cannot create the request context.
- (nullable instancetype)initWithCachePath:(NSString*)cachePath NS_DESIGNATED_INITIALIZER;
/// A context that keeps everything in memory (CEF's "incognito mode") and shares nothing with
/// any other. It is gone once it and its tabs are let go. Only for incognito windows: a
/// Profile whose folder can't be opened must never end up here.
- (nullable instancetype)initInMemory NS_DESIGNATED_INITIALIZER;
- (instancetype)init NS_UNAVAILABLE;

/// Empty for one in memory.
@property(nonatomic, readonly, copy) NSString* cachePath;

/// Sets a cookie for `url` (http or https) in this profile. `completion` runs on the
/// main thread with YES if Chromium accepted the cookie.
- (void)setCookie:(UBCookie*)cookie
           forURL:(NSString*)url
       completion:(void (^)(BOOL success))completion;

/// The cookies Chromium would send to `url`, HttpOnly ones included. `completion` runs
/// on the main thread.
- (void)cookiesForURL:(NSString*)url
           completion:(void (^)(NSArray<UBCookie*>* cookies))completion;

/// Deletes the cookies Chromium would send to `url`. `completion` runs on the main thread
/// with how many there were.
- (void)deleteCookiesForURL:(NSString*)url completion:(void (^)(NSInteger count))completion;

/// Tells Chromium the user's answer for `origin`: allowed, blocked, or (nil) to ask.
- (void)setPermission:(UBPermissionKind)kind origin:(NSString*)origin allowed:(nullable NSNumber*)allowed;

/// Writes pending cookie changes to disk now. `completion` runs on the main thread.
- (void)flushCookiesWithCompletion:(void (^)(void))completion;

@end

NS_ASSUME_NONNULL_END
