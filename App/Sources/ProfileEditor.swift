import SwiftUI
import UsunCore

/// The New / Edit Profile sheet: name, icon (an emoji, or the profile's symbol or letter
/// as it is), color, the theme (Light | Dark, Intensity, Grain, as in the theme editor),
/// and Delete for an existing one.
struct ProfileEditorView: View {
    let title: String
    let canDelete: Bool
    let onSave: (_ name: String, _ icon: String, _ color: String, _ theme: ProfileTheme) -> Void
    let onCancel: () -> Void
    let onDelete: () -> Void
    @State var name: String
    @State var icon: String
    @State var color: String
    @State var appearance: ThemeAppearance
    @State var intensity: Double
    @State var grain: Double
    @State var glass: Double

    /// The icon it opened with when that isn't one of the emoji (a symbol or the letter):
    /// shown first, so it can be kept.
    private var otherIcon: String? {
        ProfilePalette.icons.contains(initialIcon) ? nil : initialIcon
    }
    private let initialIcon: String

    init(
        title: String, canDelete: Bool,
        onSave: @escaping (_ name: String, _ icon: String, _ color: String, _ theme: ProfileTheme) -> Void,
        onCancel: @escaping () -> Void, onDelete: @escaping () -> Void,
        name: String, icon: String, color: String, theme: ProfileTheme
    ) {
        self.title = title
        self.canDelete = canDelete
        self.onSave = onSave
        self.onCancel = onCancel
        self.onDelete = onDelete
        _name = State(initialValue: name)
        _icon = State(initialValue: icon)
        _color = State(initialValue: color)
        _appearance = State(initialValue: theme.appearance)
        _intensity = State(initialValue: theme.intensity)
        _grain = State(initialValue: theme.grain)
        _glass = State(initialValue: theme.glass)
        initialIcon = icon
    }

    private var trimmedName: String {
        name.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(title)
                .font(Theme.display(15))
                .foregroundColor(Theme.foreground)

            TextField("Name", text: $name)
                .textFieldStyle(.roundedBorder)
                .font(Theme.ui(13))

            Text("Icon")
                .font(Theme.ui(12, .medium))
                .foregroundColor(Theme.muted)
            LazyVGrid(columns: Array(repeating: GridItem(.fixed(32), spacing: 6), count: 8), alignment: .leading, spacing: 6) {
                ForEach((otherIcon.map { [$0] } ?? []) + ProfilePalette.icons, id: \.self) { candidate in
                    Button {
                        icon = candidate
                    } label: {
                        ProfileIconView(
                            profile: ProfileRecord(id: "", name: name, icon: candidate, color: color, position: 0),
                            size: 17
                        )
                            .environment(\.themePalette, ThemePalette.fallback)
                            .frame(width: 32, height: 32)
                            .background(
                                RoundedRectangle(cornerRadius: 7)
                                    .fill(Color.white.opacity(icon == candidate ? 0.15 : 0.04))
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 7)
                                    .stroke(Color(profileHex: color), lineWidth: icon == candidate ? 1.5 : 0)
                            )
                    }
                    .buttonStyle(.plain)
                }
            }

            Text("Color")
                .font(Theme.ui(12, .medium))
                .foregroundColor(Theme.muted)
            HStack(spacing: 10) {
                ForEach(ProfilePalette.colors, id: \.self) { candidate in
                    Button {
                        color = candidate
                    } label: {
                        Circle()
                            .fill(Color(profileHex: candidate))
                            .frame(width: 22, height: 22)
                            .overlay(
                                Circle()
                                    .stroke(Theme.foreground, lineWidth: color.lowercased() == candidate ? 2 : 0)
                                    .padding(-3)
                            )
                    }
                    .buttonStyle(.plain)
                }
            }

            Text("Theme")
                .font(Theme.ui(12, .medium))
                .foregroundColor(Theme.muted)
            Picker("", selection: $appearance) {
                Text("Light").tag(ThemeAppearance.light)
                Text("Dark").tag(ThemeAppearance.dark)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            ThemeSliders(intensity: $intensity, grain: $grain, glass: $glass)

            HStack {
                if canDelete {
                    Button("Delete Profile…", role: .destructive, action: onDelete)
                        .font(Theme.ui(13))
                }
                Spacer()
                Button("Cancel", action: onCancel)
                    .font(Theme.ui(13))
                    .keyboardShortcut(.cancelAction)
                // Brand primary button (signature gradient).
                Button("Save") {
                    onSave(trimmedName, icon, color, ProfileTheme(appearance: appearance, intensity: intensity, grain: grain, glass: glass))
                }
                    .buttonStyle(UsunButtonStyle())
                    .keyboardShortcut(.defaultAction)
                    .disabled(trimmedName.isEmpty)
                    .opacity(trimmedName.isEmpty ? 0.5 : 1)
            }
            .padding(.top, 6)
        }
        .padding(20)
        .frame(width: 380)
        .background(Theme.panel)
    }
}
