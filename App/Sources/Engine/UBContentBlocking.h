#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// Ad and tracker blocking for every profile (the engine cancels matching requests).
/// Call from the main thread; takes effect for requests that start afterwards.
@interface UBContentBlocking : NSObject
/// The listed hosts (lowercase, one per element). Replaces the previous list.
+ (void)setBlockedHosts:(NSArray<NSString*>*)hosts;
@property(class, nonatomic) BOOL enabled;
/// Site keys (ContentBlocking.siteKey) where nothing is blocked.
+ (void)setAllowedSites:(NSArray<NSString*>*)sites;
@end

NS_ASSUME_NONNULL_END
