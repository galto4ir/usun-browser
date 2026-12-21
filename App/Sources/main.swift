import AppKit
import UsunCore

// 1. Load Chromium Embedded Framework from Contents/Frameworks.
guard UBEngine.loadLibrary() else {
    FileHandle.standardError.write(Data("Usun Browser: could not load Chromium Embedded Framework\n".utf8))
    exit(1)
}

// 2. CEF requires our NSApplication subclass to exist before CefInitialize.
let app = UBApplication.shared
app.setActivationPolicy(.regular)

let paths = AppPaths.standard()
let delegate = AppDelegate(paths: paths)
app.delegate = delegate

// 3. Start CEF; windows open once its context is ready.
//    CEF's root is the Profiles folder: Chromium only gives a profile its own disk storage
//    when its folder is a direct child of the root (otherwise it silently goes in-memory).
//    A second launch with the same root hands itself to the running instance (onRelaunch
//    there) and CEF returns false here with a normal exit code: leave quietly.
let started = UBEngine.start(
    withRootCachePath: paths.cefRootCachePath.path,
    logFile: paths.cefLog.path,
    onReady: { delegate.engineDidBecomeReady() },
    onRelaunch: { delegate.bringToFront() }
)
guard started else {
    if UBEngine.initializationHandedOffToRunningInstance() {
        exit(0)
    }
    let code = UBEngine.initializationExitCode()
    FileHandle.standardError.write(Data("Usun Browser: CEF failed to initialize (exit code \(code))\n".utf8))
    exit(1)
}

// 4. Run until quit (⌘Q closes every tab first), then shut CEF down.
UBEngine.runMessageLoop()

// 5. AppKit's own terminate: never ran (UBApplication ends the loop instead), so do its
//    last steps here: tell observers, release every window, tab and profile, then stop CEF.
NotificationCenter.default.post(name: NSApplication.willTerminateNotification, object: app)
delegate.tearDown()
UBEngine.shutdown()
// Quit cleanly: the next start finds no crash to report.
CrashReporter.shared.end()
