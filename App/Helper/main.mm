// Entry point for every CEF sub-process (GPU, renderer, plugin, alerts).
// Order matters: sandbox first, then load the framework, then run the process.
#include "include/cef_app.h"
#include "include/cef_sandbox_mac.h"
#include "include/wrapper/cef_library_loader.h"

#import "UBRendererApp.h"

int main(int argc, char* argv[]) {
  CefScopedSandboxContext sandbox_context;
  if (!sandbox_context.Initialize(argc, argv)) {
    return 1;
  }

  CefScopedLibraryLoader library_loader;
  if (!library_loader.LoadInHelper()) {
    return 1;
  }

  CefMainArgs main_args(argc, argv);
  // The app only hooks the renderer, for DevTools frontends the app hosts itself.
  CefRefPtr<CefApp> app = new UBRendererApp();
  return CefExecuteProcess(main_args, app, nullptr);
}
