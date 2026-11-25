#import "UBEngine+Internal.h"
#import "UBTab.h"

#include <crt_externs.h>
#include <memory>

#include "include/cef_app.h"
#include "include/wrapper/cef_library_loader.h"

namespace {

std::unique_ptr<CefScopedLibraryLoader> g_library_loader;
NSMutableSet<UBTab*>* g_open_tabs;  // strong: a tab stays alive until CEF says it closed
BOOL g_quitting = NO;

class UBApp : public CefApp, public CefBrowserProcessHandler {
 public:
  explicit UBApp(void (^on_ready)(void)) : on_ready_(on_ready) {}
  UBApp(const UBApp&) = delete;
  UBApp& operator=(const UBApp&) = delete;

  CefRefPtr<CefBrowserProcessHandler> GetBrowserProcessHandler() override {
    return this;
  }

  void OnBeforeCommandLineProcessing(
      const CefString& process_type,
      CefRefPtr<CefCommandLine> command_line) override {
    if (!process_type.empty()) {
      return;  // only the browser process
    }
    // Usun principles: no background calls home, no pings.
    command_line->AppendSwitch("disable-background-networking");
    command_line->AppendSwitch("disable-component-update");
    command_line->AppendSwitch("disable-domain-reliability");
    command_line->AppendSwitch("no-pings");
  }

  void OnContextInitialized() override {
    if (on_ready_) {
      void (^ready)(void) = on_ready_;
      on_ready_ = nil;
      ready();
    }
  }

 private:
  void (^on_ready_)(void);
  IMPLEMENT_REFCOUNTING(UBApp);
};

}  // namespace

@implementation UBEngine

+ (BOOL)loadLibrary {
  g_library_loader = std::make_unique<CefScopedLibraryLoader>();
  return g_library_loader->LoadInMain() ? YES : NO;
}

+ (BOOL)startWithRootCachePath:(NSString*)rootCachePath
                       logFile:(NSString*)logFile
                       onReady:(void (^)(void))onReady {
  [[NSFileManager defaultManager] createDirectoryAtPath:rootCachePath
                            withIntermediateDirectories:YES
                                             attributes:nil
                                                  error:nil];
  g_open_tabs = [NSMutableSet set];

  CefMainArgs main_args(*_NSGetArgc(), *_NSGetArgv());
  CefSettings settings;
  settings.no_sandbox = false;
  settings.persist_session_cookies = true;
  settings.log_severity = LOGSEVERITY_WARNING;
  CefString(&settings.root_cache_path) = rootCachePath.UTF8String;
  CefString(&settings.log_file) = logFile.UTF8String;

  CefRefPtr<UBApp> app(new UBApp(onReady));
  return CefInitialize(main_args, settings, app.get(), nullptr) ? YES : NO;
}

+ (void)runMessageLoop {
  CefRunMessageLoop();
}

+ (void)closeAllTabsAndQuit {
  if (g_quitting) {
    return;
  }
  g_quitting = YES;
  if (g_open_tabs.count == 0) {
    CefQuitMessageLoop();
    return;
  }
  for (UBTab* tab in [g_open_tabs allObjects]) {
    [tab close];
  }
}

+ (void)shutdown {
  CefShutdown();
  g_library_loader.reset();
}

+ (void)tabDidOpen:(UBTab*)tab {
  [g_open_tabs addObject:tab];
}

+ (void)tabDidClose:(UBTab*)tab {
  [g_open_tabs removeObject:tab];
  if (g_quitting && g_open_tabs.count == 0) {
    CefQuitMessageLoop();
  }
}

@end
