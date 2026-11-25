#import "UBEngine.h"

#include <memory>

#include "include/wrapper/cef_library_loader.h"

namespace {
std::unique_ptr<CefScopedLibraryLoader> g_library_loader;
}  // namespace

@implementation UBEngine

+ (BOOL)loadLibrary {
  g_library_loader = std::make_unique<CefScopedLibraryLoader>();
  return g_library_loader->LoadInMain() ? YES : NO;
}

@end
