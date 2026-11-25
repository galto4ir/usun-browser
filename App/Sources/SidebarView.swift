import SwiftUI
import UsunCore

struct SidebarView: View {
    @ObservedObject var tab: TabViewModel
    let resolver: AddressResolver

    @State private var address = ""
    @FocusState private var addressFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            // Shares the top row with the window's traffic lights (they sit on the left).
            HStack(spacing: 2) {
                Spacer()
                NavButton(symbol: "chevron.left", help: "Back (⌘[)", enabled: tab.canGoBack) {
                    tab.tab.goBack()
                }
                NavButton(symbol: "chevron.right", help: "Forward (⌘])", enabled: tab.canGoForward) {
                    tab.tab.goForward()
                }
                NavButton(
                    symbol: tab.isLoading ? "xmark" : "arrow.clockwise",
                    help: tab.isLoading ? "Stop" : "Reload (⌘R)",
                    enabled: true
                ) {
                    tab.isLoading ? tab.tab.stopLoading() : tab.tab.reload()
                }
            }
            .frame(height: 30)

            TextField("Search or enter address", text: $address)
                .textFieldStyle(.plain)
                .font(.system(size: 13))
                .foregroundColor(Theme.foreground)
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .background(
                    RoundedRectangle(cornerRadius: 8)
                        .fill(Color.white.opacity(addressFocused ? 0.10 : 0.06))
                )
                .focused($addressFocused)
                .onSubmit(submitAddress)

            TabRow(title: tab.displayTitle, isLoading: tab.isLoading)

            Spacer()
        }
        .padding(.top, 6)
        .padding(.horizontal, 10)
        .padding(.bottom, 10)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .onReceive(tab.$url) { newURL in
            if !addressFocused { address = newURL }
        }
    }

    private func submitAddress() {
        guard let url = resolver.resolve(address) else { return }
        tab.tab.loadURL(url.absoluteString)
        addressFocused = false
    }
}

private struct NavButton: View {
    let symbol: String
    let help: String
    let enabled: Bool
    let action: () -> Void

    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 13, weight: .medium))
                .frame(width: 26, height: 24)
                .foregroundColor(enabled ? Theme.foreground : Theme.dim)
                .background(
                    RoundedRectangle(cornerRadius: 6)
                        .fill(Color.white.opacity(hovering && enabled ? 0.08 : 0))
                )
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .help(help)
        .onHover { hovering = $0 }
    }
}

private struct TabRow: View {
    let title: String
    let isLoading: Bool

    var body: some View {
        HStack(spacing: 8) {
            Group {
                if isLoading {
                    ProgressView().controlSize(.small).scaleEffect(0.6)
                } else {
                    Image(systemName: "globe")
                }
            }
            .frame(width: 16, height: 16)
            .foregroundColor(Theme.muted)

            Text(title.isEmpty ? "New Tab" : title)
                .lineLimit(1)
                .truncationMode(.tail)
                .foregroundColor(Theme.foreground)

            Spacer(minLength: 0)
        }
        .font(.system(size: 13))
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(RoundedRectangle(cornerRadius: 8).fill(Color.white.opacity(0.10)))
    }
}
