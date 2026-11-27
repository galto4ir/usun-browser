#import "UBCookie.h"

@implementation UBCookie

- (instancetype)initWithName:(NSString*)name value:(NSString*)value {
  if (!(self = [super init])) {
    return nil;
  }
  _name = [name copy];
  _value = [value copy];
  _domain = @"";
  _path = @"/";
  _sameSite = UBCookieSameSiteUnspecified;
  return self;
}

@end
