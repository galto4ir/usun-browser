import SwiftUI
import UsunCore

/// The command bar: the field, then up to 8 visible result rows (spec §6.4). ↑/↓ choose,
/// Return opens, Esc closes. Its height is computed (`height(rows:)`) so the panel can
/// be sized exactly.
struct CommandBarView: View {
    @ObservedObject var model: CommandBarModel
    @FocusState private var focused: Bool

    static let width: CGFloat = 640
    static let fieldHeight: CGFloat = 52
    static let rowHeight: CGFloat = 40
    static let rowSpacing: CGFloat = 2
    static let listPadding: CGFloat = 6
    static let visibleRows = 8
    static let radius: CGFloat = 14

    static func listHeight(rows: Int) -> CGFloat {
        let shown = CGFloat(min(rows, visibleRows))
        return shown * rowHeight + max(shown - 1, 0) * rowSpacing + 2 * listPadding
    }

    /// The whole bar's height with `rows` results.
    static func height(rows: Int) -> CGFloat {
        rows == 0 ? fieldHeight : fieldHeight + 1 + listHeight(rows: rows)
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 15, weight: .medium))
                    .foregroundColor(Theme.muted)
                TextField("Search or enter address", text: $model.query)
                    .textFieldStyle(.plain)
                    .font(Theme.ui(17))
                    .foregroundColor(Theme.foreground)
                    .focused($focused)
                    .onSubmit { model.chooseSelected() }
                    .onExitCommand { model.cancel() }
                    .onKeyPress(.upArrow) {
                        model.moveSelection(by: -1)
                        return .handled
                    }
                    .onKeyPress(.downArrow) {
                        model.moveSelection(by: 1)
                        return .handled
                    }
            }
            .padding(.horizontal, 16)
            .frame(height: Self.fieldHeight)

            if !model.items.isEmpty {
                Rectangle().fill(Theme.hairline).frame(height: 1)
                ScrollViewReader { proxy in
                    ScrollView(.vertical, showsIndicators: false) {
                        VStack(spacing: Self.rowSpacing) {
                            ForEach(Array(model.items.enumerated()), id: \.element.id) { index, item in
                                CommandBarRow(label: model.label(for: item), isSelected: index == model.selectedIndex)
                                    .id(item.id)
                                    .onTapGesture { model.choose(at: index) }
                            }
                        }
                        .padding(Self.listPadding)
                    }
                    .frame(height: Self.listHeight(rows: model.items.count))
                    .onChange(of: model.selectedIndex) {
                        if model.items.indices.contains(model.selectedIndex) {
                            proxy.scrollTo(model.items[model.selectedIndex].id)
                        }
                    }
                }
            }
        }
        .frame(width: Self.width)
        .background(RoundedRectangle(cornerRadius: Self.radius, style: .continuous).fill(Theme.panel))
        .overlay(RoundedRectangle(cornerRadius: Self.radius, style: .continuous).strokeBorder(Theme.border, lineWidth: 1))
        .clipShape(RoundedRectangle(cornerRadius: Self.radius, style: .continuous))
        // The panel has just become key: focus the field on the next turn. With ⌘L's
        // address in it, the field selects all of it, so typing replaces it.
        .onAppear { DispatchQueue.main.async { focused = true } }
    }
}

private struct CommandBarRow: View {
    let label: CommandBarRowLabel
    let isSelected: Bool

    var body: some View {
        HStack(spacing: 10) {
            icon.frame(width: 18, height: 18)
            VStack(alignment: .leading, spacing: 1) {
                Text(label.title)
                    .font(Theme.ui(13, .medium))
                    .foregroundColor(Theme.foreground)
                    .lineLimit(1)
                if !label.subtitle.isEmpty {
                    Text(label.subtitle)
                        .font(Theme.ui(11))
                        .foregroundColor(Theme.muted)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
            }
            Spacer(minLength: 8)
            if !label.badge.isEmpty {
                Text(label.badge)
                    .font(Theme.ui(11, .medium))
                    .foregroundColor(Theme.muted)
            }
        }
        .padding(.horizontal, 10)
        .frame(height: CommandBarView.rowHeight)
        .background(
            RoundedRectangle(cornerRadius: Theme.rowRadius, style: .continuous)
                .fill(isSelected ? Theme.selectionFill : Color.clear)
        )
        .contentShape(Rectangle())
    }

    @ViewBuilder private var icon: some View {
        switch label.icon {
        case .symbol(let name):
            Image(systemName: name).font(.system(size: 13)).foregroundColor(Theme.muted)
        case .favicon(let image):
            Image(nsImage: image).resizable().interpolation(.high).frame(width: 16, height: 16)
        case .emoji(let emoji):
            Text(emoji).font(.system(size: 14))
        }
    }
}
