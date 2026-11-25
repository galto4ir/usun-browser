import AppKit
import SwiftUI

/// The About window, matching Usun Terminal's: 400 pt wide, sized to its content,
/// close button only, follows the system light/dark appearance. Esc or ⌘W closes it.
final class AboutWindowController: NSWindowController {
    static let shared = AboutWindowController()

    private static let width: CGFloat = 400

    private init() {
        let hosting = NSHostingView(rootView: AboutView().frame(width: Self.width))
        let size = NSSize(width: Self.width, height: hosting.fittingSize.height)

        let window = AboutPanel(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.titled, .closable, .fullSizeContentView],
            backing: .buffered,
            defer: true
        )
        window.title = "About Usun Browser"
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.isMovableByWindowBackground = true
        window.isReleasedWhenClosed = false
        window.contentView = hosting
        window.setContentSize(size)
        window.center()
        super.init(window: window)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not used")
    }

    func show() {
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }
}

/// Closes on Esc, like Terminal's About window.
private final class AboutPanel: NSWindow {
    override func cancelOperation(_ sender: Any?) {
        performClose(sender)
    }
}

private struct AboutView: View {
    @Environment(\.colorScheme) private var scheme

    private var dark: Bool { scheme == .dark }
    private var background: Color { dark ? Color(hex: 0x282828) : Color(hex: 0xECECEC) }
    private var foreground: Color { dark ? Color(hex: 0xF2F2F2) : Color(hex: 0x1D1D1F) }
    private var secondary: Color { dark ? Color(hex: 0xD0D0D0) : Color(hex: 0x3C3C43) }
    private var separator: Color { dark ? Color.white.opacity(0.08) : Color.black.opacity(0.1) }

    private static let creditsURL = Bundle.main.url(forResource: "Chromium Credits", withExtension: "html")

    private var versionLine: String {
        let info = Bundle.main.infoDictionary ?? [:]
        let version = info["CFBundleShortVersionString"] as? String ?? "?"
        let build = info["CFBundleVersion"] as? String ?? "?"
        return "Version \(version) (\(build))"
    }

    var body: some View {
        VStack(spacing: 0) {
            // Title bar strip (traffic lights sit here) with a hairline below, like Terminal.
            Color.clear.frame(height: 28)
            Rectangle().fill(separator).frame(height: 1)

            VStack(spacing: 0) {
                Image(nsImage: NSApp.applicationIconImage)
                    .resizable()
                    .interpolation(.high)
                    .frame(width: 84, height: 84)

                Text("Usun Browser")
                    .font(.system(size: 14, weight: .bold))
                    .foregroundColor(foreground)
                    .padding(.top, 14)
                    .padding(.bottom, 10)

                line(versionLine)
                line("Chromium Version \(UBEngine.chromiumVersion) (CEF \(UBEngine.cefVersion))")

                line("Copyright © 2026 GaltOchir Davaa.").padding(.top, 12)
                line(linked([
                    ("Open source under the ", nil),
                    ("MIT License", URL(string: "https://opensource.org/license/mit")),
                    (".", nil),
                ]))
                line(linked([("galto4ir.dev", URL(string: "https://galto4ir.dev"))]))

                Text("Named after my daughter, Usun.")
                    .font(.system(size: 11.5).italic())
                    .foregroundColor(secondary)
                    .opacity(0.6)
                    .padding(.top, 10)

                line(linked([
                    ("Usun Browser is made possible by the ", nil),
                    ("Chromium", URL(string: "https://www.chromium.org")),
                    (" and ", nil),
                    ("Chromium Embedded Framework", URL(string: "https://github.com/chromiumembedded/cef")),
                    (" open source projects, as well as other ", nil),
                    ("open source software", Self.creditsURL),
                    (".", nil),
                ]))
                .padding(.top, 12)
            }
            .padding(.top, 22)
            .padding(.horizontal, 28)
            .padding(.bottom, 24)
        }
        .frame(maxWidth: .infinity)
        .background(background.ignoresSafeArea())
        .tint(secondary)
        .environment(\.openURL, OpenURLAction { url in
            // Only web links and the bundled credits page; opened in the default browser.
            guard url.scheme == "https" || url == Self.creditsURL else { return .discarded }
            NSWorkspace.shared.open(url)
            return .handled
        })
    }

    private func line(_ text: String) -> some View {
        line(AttributedString(text))
    }

    private func line(_ text: AttributedString) -> some View {
        Text(text)
            .font(.system(size: 13))
            .foregroundColor(secondary)
            .multilineTextAlignment(.center)
            .lineSpacing(4)
            // 13 pt text with 1.45 line height, as in Terminal (19 pt per line).
            .padding(.vertical, 1.5)
            .fixedSize(horizontal: false, vertical: true)
    }

    /// Text with underlined links in the same color as the surrounding text, like Terminal.
    private func linked(_ parts: [(String, URL?)]) -> AttributedString {
        parts.reduce(into: AttributedString()) { result, part in
            var piece = AttributedString(part.0)
            if let url = part.1 {
                piece.link = url
                piece.underlineStyle = .single
            }
            result += piece
        }
    }
}
