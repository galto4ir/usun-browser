import SwiftUI
import UsunCore

/// A profile's icon (`ProfileIcon`): its emoji, its SF Symbol in the text colour, or the
/// first letter of its name in a circle.
struct ProfileIconView: View {
    let profile: ProfileRecord
    var size: CGFloat = 15

    @Environment(\.themePalette) private var palette

    var body: some View {
        switch ProfileIcon(stored: profile.icon) {
        case .emoji(let emoji):
            Text(emoji)
                .font(.system(size: size))
        case .symbol(let name):
            Image(systemName: name)
                .font(.system(size: size * 0.86, weight: .medium))
                .foregroundColor(palette.primaryText.color)
        case .letter:
            Text(String(profile.name.trimmingCharacters(in: .whitespaces).prefix(1)).uppercased())
                .font(Theme.ui(size * 0.62, .semibold))
                .foregroundColor(palette.primaryText.color)
                .frame(width: size * 1.1, height: size * 1.1)
                .background(Circle().strokeBorder(palette.secondaryText.color, lineWidth: 1))
        }
    }
}
