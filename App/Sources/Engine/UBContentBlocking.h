#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// Ad and tracker blocking for every profile (the engine cancels matching requests).
/// Call from the main thread; takes effect for requests that start afterwards.
@interface UBContentBlocking : NSObject
/// Reads and parses the blocklist at `path` plus `extraLines` (same line format:
/// "host", "host $opts", "@@host"; see App/Resources/Blocklist/blocklist.txt) on a
/// background queue, then replaces the previous list. Until then the previous list (at
/// launch: none) applies.
+ (void)loadListAtPath:(NSString*)path extraLines:(NSArray<NSString*>*)lines;
@property(class, nonatomic) BOOL enabled;
/// Site keys (ContentBlocking.siteKey) where nothing is blocked.
+ (void)setAllowedSites:(NSArray<NSString*>*)sites;
@end

NS_ASSUME_NONNULL_END
