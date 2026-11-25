#import "UBProfileContext.h"

#include "include/cef_request_context.h"

@interface UBProfileContext ()
- (CefRefPtr<CefRequestContext>)requestContext;
@end
