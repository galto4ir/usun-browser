#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// Owns Chromium Embedded Framework for the whole app.
@interface UBEngine : NSObject

/// Loads Chromium Embedded Framework from the app bundle. Call this first.
+ (BOOL)loadLibrary;

@end

NS_ASSUME_NONNULL_END
