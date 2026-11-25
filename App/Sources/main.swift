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
let started = UBEngine.start(withRootCachePath: paths.profilesDirectory.path, logFile: paths.cefLog.path) {
    delegate.engineDidBecomeReady()
}
guard started else {
    FileHandle.standardError.write(Data("Usun Browser: CEF failed to initialize\n".utf8))
    exit(1)
}

// 4. Run until quit (⌘Q closes every tab first), then shut CEF down.
UBEngine.runMessageLoop()
UBEngine.shutdown()
