#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// A cookie's SameSite rule. Unspecified: Chromium applies its default (Lax).
typedef NS_ENUM(NSInteger, UBCookieSameSite) {
  UBCookieSameSiteUnspecified,
  UBCookieSameSiteNone,
  UBCookieSameSiteLax,
  UBCookieSameSiteStrict,
};

/// One cookie of a profile.
@interface UBCookie : NSObject

- (instancetype)initWithName:(NSString*)name value:(NSString*)value NS_DESIGNATED_INITIALIZER;
- (instancetype)init NS_UNAVAILABLE;

@property(nonatomic, copy) NSString* name;
@property(nonatomic, copy) NSString* value;
/// Empty: a host-only cookie for the URL it is set for. ".example.com": that domain
/// and its subdomains.
@property(nonatomic, copy) NSString* domain;
@property(nonatomic, copy) NSString* path;
@property(nonatomic) BOOL secure;
@property(nonatomic) BOOL httpOnly;
/// nil: a session cookie (kept across launches too: persist_session_cookies is on).
@property(nonatomic, copy, nullable) NSDate* expires;
/// Unspecified by default. None needs `secure`, or Chromium refuses the cookie.
@property(nonatomic) UBCookieSameSite sameSite;

@end

NS_ASSUME_NONNULL_END
