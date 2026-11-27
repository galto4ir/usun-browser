#import "UBContentBlocking.h"

#include <string>
#include <unordered_set>

#include "UBBlocker.h"

namespace {

BOOL g_enabled = YES;  // mirrors UBBlocker's initial state

std::unordered_set<std::string> ToStringSet(NSArray<NSString*>* strings) {
  std::unordered_set<std::string> result;
  result.reserve(strings.count);
  for (NSString* string in strings) {
    const char* utf8 = string.UTF8String;
    if (utf8 && *utf8) {
      result.emplace(utf8);
    }
  }
  return result;
}

}  // namespace

@implementation UBContentBlocking

+ (void)setBlockedHosts:(NSArray<NSString*>*)hosts {
  UBBlocker::Shared().SetHosts(ToStringSet(hosts));
}

+ (BOOL)enabled {
  return g_enabled;
}

+ (void)setEnabled:(BOOL)enabled {
  g_enabled = enabled;
  UBBlocker::Shared().SetEnabled(enabled ? true : false);
}

+ (void)setAllowedSites:(NSArray<NSString*>*)sites {
  UBBlocker::Shared().SetAllowedSites(ToStringSet(sites));
}

@end
