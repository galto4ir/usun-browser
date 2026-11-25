import Foundation

/// SwiftUI-observable mirror of one UBTab's state.
final class TabViewModel: NSObject, ObservableObject, UBTabDelegate {
    let tab: UBTab

    @Published private(set) var url = ""
    @Published private(set) var title = ""
    @Published private(set) var isLoading = false
    @Published private(set) var canGoBack = false
    @Published private(set) var canGoForward = false

    /// Called once the tab's browser has closed (it can no longer show anything).
    var onTabClosed: (() -> Void)?

    init(tab: UBTab) {
        self.tab = tab
        super.init()
        tab.delegate = self
        refresh()
    }

    var displayTitle: String {
        title.isEmpty ? url : title
    }

    func tabDidChangeState(_ tab: UBTab) {
        refresh()
    }

    func tabDidClose(_ tab: UBTab) {
        onTabClosed?()
    }

    private func refresh() {
        if url != tab.url { url = tab.url }
        if title != tab.title { title = tab.title }
        if isLoading != tab.isLoading { isLoading = tab.isLoading }
        if canGoBack != tab.canGoBack { canGoBack = tab.canGoBack }
        if canGoForward != tab.canGoForward { canGoForward = tab.canGoForward }
    }
}
