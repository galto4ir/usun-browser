import SwiftUI
import UsunCore

/// Every tab with a video in the picture-in-picture window, in the order they went there
/// (any window, any profile). TabViewModel keeps it up to date.
final class PictureInPictureTracker: ObservableObject {
    static let shared = PictureInPictureTracker()

    @Published private(set) var models: [TabViewModel] = []

    func update(_ model: TabViewModel, inPictureInPicture: Bool) {
        let listed = models.contains { $0 === model }
        if inPictureInPicture, !listed {
            models.append(model)
        } else if !inPictureInPicture, listed {
            models.removeAll { $0 === model }
        }
    }
}

/// The sidebar's bottom section, above the memory line: one row per tab of this window
/// whose video plays in picture-in-picture, stacked. A click goes back to the tab (the video
/// comes back into the page); the close button closes the picture-in-picture window and
/// pauses the video. Empty, it takes no room.
struct PictureInPictureStack: View {
    @ObservedObject var session: WindowSession
    @ObservedObject var tracker: PictureInPictureTracker = .shared
    let onShow: (_ profileID: String, _ tabID: String) -> Void

    var body: some View {
        let rows = tracker.models.compactMap { model -> (TabViewModel, String)? in
            guard let state = session.states.values.first(where: { $0.model(model.id) === model }) else { return nil }
            return (model, state.profileRecord.id)
        }
        VStack(spacing: 2) {
            ForEach(rows, id: \.0.id) { model, profileID in
                PictureInPictureRow(model: model,
                                    onShow: { onShow(profileID, model.id) },
                                    onClose: { model.tab?.closePictureInPicture() })
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .padding(.horizontal, 4)
        .padding(.bottom, rows.isEmpty ? 0 : 4)
        .animation(.easeOut(duration: 0.2), value: rows.map(\.0.id))
    }
}

struct PictureInPictureRow: View {
    @ObservedObject var model: TabViewModel
    let onShow: () -> Void
    let onClose: () -> Void
    @Environment(\.themePalette) private var palette
    @State private var hovering = false

    var body: some View {
        HStack(spacing: 8) {
            TabIcon(model: model)
                .frame(width: 16, height: 16)
            VStack(alignment: .leading, spacing: 1) {
                Text(model.displayTitle)
                    .font(Theme.ui(12, .medium))
                    .foregroundColor(palette.primaryText.color)
                    .lineLimit(1)
                    .truncationMode(.tail)
                HStack(spacing: 4) {
                    Image(systemName: "pip")
                        .font(.system(size: 9, weight: .medium))
                    Text("Picture in Picture")
                        .font(Theme.ui(10.5))
                }
                .foregroundColor(palette.tertiaryText.color)
            }
            Spacer(minLength: 4)
            Button(action: onClose) {
                Image(systemName: "xmark")
                    .font(.system(size: 9, weight: .bold))
                    .frame(width: 18, height: 18)
                    .background(Circle().fill(hovering ? palette.hover.color : .clear))
            }
            .buttonStyle(.plain)
            .foregroundColor(palette.secondaryText.color)
            .help("Close Picture in Picture")
            .accessibilityLabel("Close Picture in Picture")
            .pointingHandCursor()
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(hovering ? palette.hover.color : palette.hairline.color.opacity(0.5))
        )
        .contentShape(Rectangle())
        .onTapGesture(perform: onShow)
        .onHover { hovering = $0 }
        .help("Back to the tab")
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(model.displayTitle), Picture in Picture")
        .accessibilityAddTraits(.isButton)
    }
}
