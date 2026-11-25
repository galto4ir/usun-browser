#import "UBEngine.h"

@class UBTab;

/// Used only by UBTab to register browsers that are still open.
@interface UBEngine ()
+ (void)tabDidOpen:(UBTab*)tab;
+ (void)tabDidClose:(UBTab*)tab;
@end
