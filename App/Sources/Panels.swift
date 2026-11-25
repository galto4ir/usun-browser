import SwiftUI

/// A small filled button in the profile color, like Usun Terminal's chips.
struct UsunButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 13, weight: .semibold))
            .foregroundColor(Theme.background)
            .padding(.horizontal, 14)
            .padding(.vertical, 6)
            .background(
                RoundedRectangle(cornerRadius: 7)
                    .fill(Theme.defaultAccent.opacity(configuration.isPressed ? 0.7 : 1))
            )
    }
}

/// Shown when a window has no tabs (like Usun Terminal's empty profile).
struct EmptyTabsPanel: View {
    let onNewTab: () -> Void

    var body: some View {
        VStack(spacing: 10) {
            Text("No tabs open")
                .font(.system(size: 15, weight: .semibold))
                .foregroundColor(Theme.foreground)
            Button("New Tab", action: onNewTab)
                .buttonStyle(UsunButtonStyle())
            Text("or press ⌘T")
                .font(.system(size: 12))
                .foregroundColor(Theme.muted)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.background)
    }
}

/// Shown over a tab whose page crashed (spec §9).
struct CrashedTabPanel: View {
    let onReload: () -> Void

    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: "exclamationmark.triangle")
                .font(.system(size: 30))
                .foregroundColor(Theme.muted)
            Text("This page crashed")
                .font(.system(size: 15, weight: .semibold))
                .foregroundColor(Theme.foreground)
            Text("Its process stopped unexpectedly. Other tabs are not affected.")
                .font(.system(size: 12))
                .foregroundColor(Theme.muted)
            Button("Reload", action: onReload)
                .buttonStyle(UsunButtonStyle())
                .padding(.top, 4)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.background)
    }
}
