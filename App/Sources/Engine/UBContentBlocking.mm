#import "UBContentBlocking.h"

#include <fstream>
#include <memory>
#include <sstream>
#include <string>
#include <unordered_set>
#include <vector>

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

+ (void)loadListAtPath:(NSString*)path extraLines:(NSArray<NSString*>*)lines {
  std::string file(path.length ? path.fileSystemRepresentation : "");
  std::vector<std::string> extra;
  for (NSString* line in lines) {
    const char* utf8 = line.UTF8String;
    if (utf8) extra.emplace_back(utf8);
  }
  UBBlocker::Shared().BeginLoading();  // requests wait for the list rather than slip through
  dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
    auto list = std::make_shared<UBBlocker::List>();
    std::ifstream in(file, std::ios::binary);
    if (in) {
      std::ostringstream text;
      text << in.rdbuf();
      UBBlocker::Parse(text.str(), *list);
    } else {
      NSLog(@"Usun: could not read the blocklist at %s; only extra hosts are blocked", file.c_str());
    }
    for (const std::string& line : extra) {
      UBBlocker::Parse(line, *list);
    }
    UBBlocker::Shared().SetList(std::move(list));
  });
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
