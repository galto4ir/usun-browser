#import "UBProfileContext+Internal.h"

#include "include/cef_request_context_handler.h"

@implementation UBProfileContext {
  CefRefPtr<CefRequestContext> _requestContext;
}

- (nullable instancetype)initWithCachePath:(NSString*)cachePath {
  if (!(self = [super init])) {
    return nil;
  }
  _cachePath = [cachePath copy];
  [[NSFileManager defaultManager] createDirectoryAtPath:cachePath
                            withIntermediateDirectories:YES
                                             attributes:nil
                                                  error:nil];
  CefRequestContextSettings settings;
  CefString(&settings.cache_path) = cachePath.UTF8String;
  settings.persist_session_cookies = true;
  _requestContext = CefRequestContext::CreateContext(settings, nullptr);
  if (!_requestContext) {
    return nil;
  }
  return self;
}

- (CefRefPtr<CefRequestContext>)requestContext {
  return _requestContext;
}

@end
