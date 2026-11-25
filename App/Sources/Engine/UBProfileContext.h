#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// One isolated browsing profile: its own cookies, storage, cache and logins.
@interface UBProfileContext : NSObject

/// `cachePath` must be a direct child of the root cache path passed to UBEngine; anywhere
/// else Chromium logs "Cannot create profile" and silently uses an in-memory profile.
/// Its name must not be "Default" (any case): that is Chromium's own profile folder.
/// Returns nil if CEF cannot create the request context.
- (nullable instancetype)initWithCachePath:(NSString*)cachePath NS_DESIGNATED_INITIALIZER;
- (instancetype)init NS_UNAVAILABLE;

@property(nonatomic, readonly, copy) NSString* cachePath;

@end

NS_ASSUME_NONNULL_END
