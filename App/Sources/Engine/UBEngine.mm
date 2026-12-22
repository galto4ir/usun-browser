#import "UBExtensions.h"
#import "UBEngine+Internal.h"
#import "UBDownloads+Internal.h"
#import "UBDevToolsClient.h"
#import "UBTab+Internal.h"

#include <crt_externs.h>
#include <memory>
#include <string>
#include <vector>

#include "include/cef_app.h"
#include "include/cef_version.h"
#include "include/wrapper/cef_library_loader.h"

/// In UBExtensions.mm.
CefRefPtr<CefClient> UBNewStrayWindowClient();

namespace {

std::unique_ptr<CefScopedLibraryLoader> g_library_loader;
NSMutableSet<UBTab*>* g_open_tabs;  // strong: a tab stays alive until CEF says it closed
// DevTools browsers are not tabs, but quitting must wait for them too: CefShutdown with a
// browser still open hangs or crashes.
std::vector<CefRefPtr<UBDevToolsClient>> g_open_devtools;
BOOL g_quitting = NO;
BOOL g_quit_loop_called = NO;

/// Seconds closeAllTabsAndQuit waits for tabs before ending the loop anyway.
constexpr int64_t kQuitWatchdogSeconds = 3;

/// Merged into any existing --disable-features: features that call home or advertise, and
/// FedCm ("Sign in with Google" style prompts, navigator.credentials.get({identity})): its
/// account dialog is Chrome's and needs a Chrome browser window around the tab, which a CEF
/// tab doesn't have, so showing it crashed the app (null dereference in
/// chrome/browser/ui/webid/identity_dialog_controller.cc, 2026-12-15). Without it the request
/// is refused, as in Chrome with third-party sign-in blocked, and sites fall back to their
/// own sign-in buttons and popups.
constexpr char kDisabledFeatures[] =
    "MediaRouter,DialMediaRouteProvider,PrivacySandboxAdsAPIs,"
    "OptimizationHints,InterestFeedContentSuggestions,FedCm";

bool AllBrowsersClosed() {
  return g_open_tabs.count == 0 && g_open_devtools.empty() && !UBExtensionWindow.isAnyOpen;
}

void QuitMessageLoopOnce() {
  if (g_quit_loop_called) {
    return;
  }
  g_quit_loop_called = YES;
  CefQuitMessageLoop();
}

class UBApp : public CefApp, public CefBrowserProcessHandler {
 public:
  UBApp(void (^on_ready)(void), void (^on_relaunch)(void))
      : on_ready_(on_ready), on_relaunch_(on_relaunch) {}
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

    std::string features = kDisabledFeatures;
    if (command_line->HasSwitch("disable-features")) {
      std::string existing = command_line->GetSwitchValue("disable-features");
      if (!existing.empty()) {
        features = existing + "," + features;
      }
    }
    command_line->AppendSwitchWithValue("disable-features", features);
  }

  /// For windows Chrome opens by itself.
  CefRefPtr<CefClient> GetDefaultClient() override { return UBNewStrayWindowClient(); }

  void OnContextInitialized() override {
    if (on_ready_) {
      void (^ready)(void) = on_ready_;
      on_ready_ = nil;
      ready();
    }
  }

  bool OnAlreadyRunningAppRelaunch(CefRefPtr<CefCommandLine> command_line,
                                   const CefString& current_directory) override {
    // Handled: CEF's default would open a new Chrome-styled window.
    if (on_relaunch_) {
      on_relaunch_();
    }
    return true;
  }

 private:
  void (^on_ready_)(void);
  void (^on_relaunch_)(void);
  IMPLEMENT_REFCOUNTING(UBApp);
};

}  // namespace

@implementation UBEngine

+ (NSString*)chromiumVersion {
  return [NSString stringWithFormat:@"%d.%d.%d.%d", CHROME_VERSION_MAJOR, CHROME_VERSION_MINOR,
                                    CHROME_VERSION_BUILD, CHROME_VERSION_PATCH];
}

+ (NSString*)cefVersion {
  return [NSString stringWithFormat:@"%d.%d.%d", CEF_VERSION_MAJOR, CEF_VERSION_MINOR,
                                    CEF_VERSION_PATCH];
}

+ (BOOL)loadLibrary {
  g_library_loader = std::make_unique<CefScopedLibraryLoader>();
  return g_library_loader->LoadInMain() ? YES : NO;
}

+ (BOOL)startWithRootCachePath:(NSString*)rootCachePath
                       logFile:(NSString*)logFile
                       onReady:(void (^)(void))onReady
                    onRelaunch:(void (^)(void))onRelaunch {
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

  CefRefPtr<UBApp> app(new UBApp(onReady, onRelaunch));
  return CefInitialize(main_args, settings, app.get(), nullptr) ? YES : NO;
}

+ (int)initializationExitCode {
  return CefGetExitCode();
}

+ (BOOL)initializationHandedOffToRunningInstance {
  return CefGetExitCode() == CEF_RESULT_CODE_NORMAL_EXIT_PROCESS_NOTIFIED;
}

+ (void)runMessageLoop {
  CefRunMessageLoop();
  // However the loop ended, a pending watchdog must never call CefQuitMessageLoop
  // now (during or after CefShutdown).
  g_quit_loop_called = YES;
}

+ (void)closeAllTabsAndQuit {
  if (g_quitting) {
    return;
  }
  g_quitting = YES;
  if (AllBrowsersClosed()) {
    QuitMessageLoopOnce();
    return;
  }
  // Closing a tab closes its DevTools too (UBTab -close); a DevTools browser created
  // after its tab closed closes itself (UBDevToolsClient::OnAfterCreated).
  for (UBTab* tab in [g_open_tabs allObjects]) {
    [tab close];
  }
  [UBExtensionWindow closeAll];
  // A browser that never reports OnBeforeClose must not keep the app running.
  dispatch_after(dispatch_time(DISPATCH_TIME_NOW, kQuitWatchdogSeconds * NSEC_PER_SEC),
                 dispatch_get_main_queue(), ^{
                   if (g_quit_loop_called) {
                     return;
                   }
                   NSMutableArray<NSString*>* stuck = [NSMutableArray array];
                   for (UBTab* tab in g_open_tabs) {
                     [stuck addObject:tab.url];
                   }
                   NSLog(@"Usun: %lu tab(s) and %lu DevTools browser(s) did not close in "
                         @"time, quitting anyway: %@",
                         (unsigned long)stuck.count, (unsigned long)g_open_devtools.size(),
                         stuck);
                   QuitMessageLoopOnce();
                 });
}

+ (BOOL)isQuitting {
  return g_quitting;
}

+ (void)shutdown {
  // Tabs still registered here (watchdog quit, SIGTERM, quit before ready) still hold
  // CEF objects: release them now, not at exit() after libcef is gone.
  for (UBTab* tab in g_open_tabs) {
    [tab releaseEngineObjects];
  }
  [g_open_tabs removeAllObjects];
  for (const auto& client : g_open_devtools) {
    client->ReleaseEngineObjects();
  }
  g_open_devtools.clear();
  [UBExtensionWindow releaseEngineObjects];
  [UBDownloads.shared releaseEngineObjects];
  CefShutdown();
  g_open_tabs = nil;
  g_library_loader.reset();
}

+ (void)tabDidOpen:(UBTab*)tab {
  [g_open_tabs addObject:tab];
  if (g_quitting) {
    [tab close];  // created during quit: close it right away
  }
}

+ (void)tabDidClose:(UBTab*)tab {
  [g_open_tabs removeObject:tab];
  if (g_quitting && AllBrowsersClosed()) {
    QuitMessageLoopOnce();
  }
}

+ (void)extensionWindowDidClose {
  if (g_quitting && AllBrowsersClosed()) {
    QuitMessageLoopOnce();
  }
}

+ (void)devToolsDidOpen:(UBDevToolsClient*)client {
  for (const auto& open : g_open_devtools) {
    if (open.get() == client) {
      return;  // already registered
    }
  }
  g_open_devtools.emplace_back(client);
}

+ (void)devToolsDidClose:(UBDevToolsClient*)client {
  // Keep the client alive until it has left the vector: this may be its last reference.
  CefRefPtr<UBDevToolsClient> keep(client);
  std::erase_if(g_open_devtools,
                [client](const CefRefPtr<UBDevToolsClient>& open) { return open.get() == client; });
  if (g_quitting && AllBrowsersClosed()) {
    QuitMessageLoopOnce();
  }
}

+ (UBTab*)tabForBrowserID:(int)browserID {
  for (UBTab* tab in g_open_tabs) {
    if (tab.browserIdentifier == browserID) {
      return tab;
    }
  }
  return nil;
}

+ (void)requestBlockedForBrowserID:(int)browserID siteKey:(NSString*)siteKey {
  for (UBTab* tab in g_open_tabs) {
    if (tab.browserIdentifier == browserID) {
      [tab requestWasBlocked:siteKey];
      return;
    }
  }
  // Unknown id (DevTools, a tab that already closed): nothing to count.
}

@end
