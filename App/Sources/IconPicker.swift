import AppKit
import SwiftUI
import UsunCore

/// The Profile icon picker, as in Arc: a dark rounded popover with an Emoji | Icon
/// segmented control and a trash button (back to the name's first letter) at the top,
/// then a grid, 8 to a row: the palette's emoji plus "More…" (the system emoji picker),
/// or the 64 symbols (`ProfileIcon.symbols`) in white, the chosen one in a lighter
/// rounded square. A choice is saved at once.
struct IconPicker: View {
    enum Tab: Hashable { case emoji, icon }

    let current: ProfileIcon
    let onChoose: (ProfileIcon) -> Void

    @State private var tab: Tab
    @State private var typed = ""
    @FocusState private var typing: Bool

    static let columns = 8
    private static let cell: CGFloat = 30

    init(current: ProfileIcon, onChoose: @escaping (ProfileIcon) -> Void) {
        self.current = current
        self.onChoose = onChoose
        if case .symbol = current {
            _tab = State(initialValue: .icon)
        } else {
            _tab = State(initialValue: .emoji)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Picker("", selection: $tab) {
                    Text("Emoji").tag(Tab.emoji)
                    Text("Icon").tag(Tab.icon)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 150)
                Spacer(minLength: 0)
                Button {
                    onChoose(.letter)
                } label: {
                    Image(systemName: "trash")
                        .font(.system(size: 13, weight: .medium))
                        .frame(width: 26, height: 24)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .foregroundColor(.white.opacity(0.75))
                .help("Remove the icon (show the first letter of the name)")
            }

            LazyVGrid(columns: Array(repeating: GridItem(.fixed(Self.cell), spacing: 4), count: Self.columns),
                      alignment: .leading, spacing: 4) {
                switch tab {
                case .icon:
                    ForEach(ProfileIcon.symbols, id: \.self) { name in
                        cell(isSelected: current == .symbol(name), help: name) {
                            Image(systemName: name)
                                .font(.system(size: 14, weight: .medium))
                                .foregroundColor(.white)
                        } action: {
                            onChoose(.symbol(name))
                        }
                    }
                case .emoji:
                    ForEach(ProfilePalette.icons, id: \.self) { emoji in
                        cell(isSelected: current == .emoji(emoji), help: emoji) {
                            Text(emoji).font(.system(size: 17))
                        } action: {
                            onChoose(.emoji(emoji))
                        }
                    }
                }
            }

            if tab == .emoji {
                HStack(spacing: 8) {
                    // The system emoji picker types into this field; the emoji is taken from it.
                    TextField("Or type an emoji", text: $typed)
                        .textFieldStyle(.roundedBorder)
                        .focused($typing)
                        .frame(width: 150)
                        .onChange(of: typed) {
                            if let emoji = Self.lastEmoji(in: typed) { onChoose(.emoji(emoji)) }
                            if !typed.isEmpty { typed = "" }
                        }
                    Button("More…") {
                        typing = true
                        NSApp.orderFrontCharacterPalette(nil)
                    }
                    .help("Choose from every emoji")
                }
            }
        }
        .padding(12)
        .frame(width: CGFloat(Self.columns) * (Self.cell + 4) + 20)
        .background(Color(white: 0.13))
        .environment(\.colorScheme, .dark)
    }

    private func cell<Content: View>(
        isSelected: Bool, help: String, @ViewBuilder content: () -> Content, action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            content()
                .frame(width: Self.cell, height: Self.cell)
                .background(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(Color.white.opacity(isSelected ? 0.2 : 0))
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(help)
    }

    /// The last emoji in `text`, or nil (letters, digits and symbols that only become
    /// emoji with a variation selector don't count unless they carry one).
    static func lastEmoji(in text: String) -> String? {
        text.reversed().first { character in
            guard let first = character.unicodeScalars.first else { return false }
            return first.properties.isEmojiPresentation
                || (first.properties.isEmoji && character.unicodeScalars.count > 1)
        }.map(String.init)
    }
}

/// The icon picker for one profile, as the Profile menu shows it.
struct IconPickerPopover: View {
    @ObservedObject var model: ProfileMenuModel
    let profileID: String
    @ObservedObject private var profiles: ProfileManager

    init(model: ProfileMenuModel, profileID: String) {
        self.model = model
        self.profileID = profileID
        profiles = model.profiles
    }

    var body: some View {
        IconPicker(current: ProfileIcon(stored: profiles.profile(profileID)?.icon ?? "")) { icon in
            model.setIcon(profileID, icon)
        }
    }
}
