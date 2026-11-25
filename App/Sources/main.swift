import Foundation

if UBEngine.loadLibrary() {
    print("Usun Browser: CEF library loaded")
    exit(0)
} else {
    print("Usun Browser: could not load Chromium Embedded Framework")
    exit(1)
}
