#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// One isolated browsing profile: its own cookies, storage, cache and logins.
@interface UBProfileContext : NSObject

/// `cachePath` must be inside the root cache path passed to UBEngine.
- (instancetype)initWithCachePath:(NSString*)cachePath NS_DESIGNATED_INITIALIZER;
- (instancetype)init NS_UNAVAILABLE;

@property(nonatomic, readonly, copy) NSString* cachePath;

@end

NS_ASSUME_NONNULL_END
