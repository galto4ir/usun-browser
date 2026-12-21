import AppKit
import SwiftUI

/// The Library's Suggest page: the Usun site's feature-idea form in a web view, in the
/// window's current profile. Made when first shown, closed with the Library, so it costs
/// nothing otherwise. Not a tab: the tab list and the tab sleeper never see it.
@MainActor
final class SuggestPage: NSObject, ObservableObject, UBTabDelegate {
    static let url = "https://usun.galto4ir.dev/contact?embed=1"

    @Published private(set) var tab: UBTab?
    @Published private(set) var loading = false
    /// The page didn't load (no network, unknown site) or answered with an HTTP error.
    @Published private(set) var failed = false
    /// A link on the page to somewhere else: opened as a normal tab.
    var onOpenTab: ((URL) -> Void)?

    func load(profile: UBProfileContext) {
        guard tab == nil else { return }
        failed = false
        loading = true
        let made = UBTab(url: Self.url, profile: profile)
        made.delegate = self
        tab = made
    }

    func retry() {
        failed = false
        loading = true
        tab?.loadURL(Self.url)
    }

    func close() {
        tab?.delegate = nil
        tab?.close()
        tab = nil
        loading = false
        failed = false
    }

    // MARK: UBTabDelegate

    nonisolated func tabDidChangeState(_ tab: UBTab) {
        MainActor.assumeIsolated {
            guard tab === self.tab else { return }
            let status = tab.mainFrameStatus
            loading = tab.isLoading
            if !tab.isLoading { failed = status < 0 || status >= 400 || tab.isCrashed }
        }
    }

    nonisolated func tabDidClose(_ tab: UBTab) {
        MainActor.assumeIsolated {
            if tab === self.tab { self.tab = nil }
        }
    }

    nonisolated func tab(_ tab: UBTab, wantsNewTabWithURL url: String, background: Bool) {
        MainActor.assumeIsolated {
            if let target = URL(string: url) { onOpenTab?(target) }
        }
    }
}

/// Puts the Suggest page's web view in SwiftUI.
struct SuggestWebView: NSViewRepresentable {
    let tab: UBTab

    func makeNSView(context: Context) -> NSView {
        let container = NSView()
        container.wantsLayer = true
        container.layer?.cornerRadius = 10
        container.layer?.masksToBounds = true
        place(in: container)
        return container
    }

    func updateNSView(_ container: NSView, context: Context) {
        if tab.view.superview !== container { place(in: container) }
    }

    private func place(in container: NSView) {
        container.subviews.forEach { $0.removeFromSuperview() }
        tab.view.frame = container.bounds
        tab.view.autoresizingMask = [.width, .height]
        container.addSubview(tab.view)
    }
}
