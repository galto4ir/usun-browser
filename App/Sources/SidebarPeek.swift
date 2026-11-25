import AppKit
import SwiftUI
import UsunCore

/// A still copy of a profile's sidebar, laid out like SidebarView, that slides in beside
/// the shown one during a profile switch. It takes no input and focuses nothing.
struct SidebarPeek: View {
    struct Snapshot {
        var profile: ProfileRecord
        var pinned: [TabRecord]
        var today: [TabRecord]
        var selectedID: String?
        var favicons: [String: NSImage]
    }

    let snapshot: Snapshot

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 2) {
                Spacer()
                NavButton(symbol: "chevron.left", help: "", enabled: false) {}
                NavButton(symbol: "chevron.right", help: "", enabled: false) {}
                NavButton(symbol: "arrow.clockwise", help: "", enabled: false) {}
            }
            .frame(height: 28)

            ProfileTitleRow(profile: snapshot.profile, onEdit: {})

            Text("Search or enter address")
                .font(Theme.ui(13))
                .foregroundColor(Theme.muted.opacity(0.6))
                .lineLimit(1)
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 8).fill(Color.white.opacity(0.06)))

            VStack(spacing: 2) {
                ForEach(snapshot.pinned) { row($0) }
                TodayDivider(showsClear: !snapshot.today.isEmpty) {}
                ForEach(snapshot.today) { row($0) }
                NewTabLabel()
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 8)
        .padding(.bottom, 4)
        .frame(minWidth: 0, maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .clipped()
        .allowsHitTesting(false)
    }

    private func row(_ record: TabRecord) -> some View {
        HStack(spacing: 8) {
            Group {
                if let favicon = snapshot.favicons[record.id] {
                    Image(nsImage: favicon).resizable().interpolation(.high)
                } else {
                    Image(systemName: "globe").foregroundColor(Theme.muted)
                }
            }
            .frame(width: 16, height: 16)
            Text(record.displayTitle)
                .lineLimit(1)
                .truncationMode(.tail)
                .foregroundColor(Theme.rowText)
            Spacer(minLength: 0)
        }
        .font(Theme.ui(13))
        .padding(.horizontal, 10)
        .frame(height: Theme.tabRowHeight)
        .background {
            if record.id == snapshot.selectedID {
                RoundedRectangle(cornerRadius: Theme.rowRadius).fill(Theme.selectionFill)
            }
        }
    }
}
