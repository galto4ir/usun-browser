#pragma once

#import <Foundation/Foundation.h>

#include "include/internal/cef_string.h"

/// A CEF string as an NSString (empty if it is not valid UTF-8).
inline NSString* ToNSString(const CefString& value) {
  return [NSString stringWithUTF8String:value.ToString().c_str()] ?: @"";
}
