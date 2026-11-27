import AppKit
import SwiftUI
import UsunCore

/// A profile's theme while it is being edited: every change shows at once (the window and
/// sidebar redraw from `ProfileManager.preview`), and `commit` saves it.
final class ThemeEditorModel: ObservableObject {
    let profileID: String
    private let profiles: ProfileManager
    /// The profile as saved when editing began (for `commit` to tell what changed).
    private let original: ProfileRecord?

    @Published var color: String { didSet { preview() } }
    @Published var appearance: ThemeAppearance { didSet { preview() } }
    @Published var intensity: Double { didSet { preview() } }
    @Published var grain: Double { didSet { preview() } }

    init(profiles: ProfileManager, profileID: String) {
        self.profiles = profiles
        self.profileID = profileID
        let record = profiles.profile(profileID)
        original = record
        color = record?.color ?? ProfilePalette.colors[0]
        appearance = record?.appearance ?? ProfileTheme.newProfile.appearance
        intensity = record?.intensity ?? ProfileTheme.newProfile.intensity
        grain = record?.grain ?? ProfileTheme.newProfile.grain
    }

    /// The profile with the edited theme (nil if it was deleted meanwhile).
    var edited: ProfileRecord? {
        guard var record = profiles.profile(profileID) else { return nil }
        record.color = color
        record.theme = ProfileTheme(appearance: appearance, intensity: intensity, grain: grain)
        return record
    }

    /// Saves the theme (the popover closed). If the store refuses, the saved theme comes back.
    func commit() throws {
        guard let record = edited else { return }
        guard record != original else { return }
        do {
            try profiles.update(record)
        } catch {
            profiles.reload()
            throw error
        }
    }

    private func preview() {
        if let record = edited { profiles.preview(record) }
    }
}

/// The theme editor, as in Arc: the palette's colours and a colour well, Light | Dark,
/// and the Intensity and Grain sliders. The sidebar and window follow as you change them.
struct ThemeEditor: View {
    @ObservedObject var model: ThemeEditorModel

    private var colorBinding: Binding<Color> {
        Binding(
            get: { Color(profileHex: model.color) },
            set: { newValue in
                if let hex = NSColor(newValue).usingColorSpace(.sRGB).map(Self.hex) { model.color = hex }
            }
        )
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 8) {
                ForEach(ProfilePalette.colors, id: \.self) { candidate in
                    Button {
                        model.color = candidate
                    } label: {
                        Circle()
                            .fill(Color(profileHex: candidate))
                            .frame(width: 20, height: 20)
                            .overlay(
                                Circle()
                                    .stroke(Color.primary, lineWidth: model.color.lowercased() == candidate ? 2 : 0)
                                    .padding(-3)
                            )
                    }
                    .buttonStyle(.plain)
                    .help(candidate)
                }
                ColorPicker("", selection: colorBinding, supportsOpacity: false)
                    .labelsHidden()
                    .help("Any colour")
            }

            Picker("", selection: $model.appearance) {
                Text("Light").tag(ThemeAppearance.light)
                Text("Dark").tag(ThemeAppearance.dark)
            }
            .pickerStyle(.segmented)
            .labelsHidden()

            ThemeSliders(intensity: $model.intensity, grain: $model.grain)
        }
        .padding(14)
        .frame(width: 270)
    }

    static func hex(_ color: NSColor) -> String {
        ThemeColor(red: Double(color.redComponent), green: Double(color.greenComponent),
                   blue: Double(color.blueComponent)).hex
    }
}

/// The Intensity and Grain sliders (the theme editor and the Edit Profile sheet).
struct ThemeSliders: View {
    @Binding var intensity: Double
    @Binding var grain: Double

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            labelled("Intensity", $intensity)
            labelled("Grain", $grain)
        }
    }

    private func labelled(_ title: String, _ value: Binding<Double>) -> some View {
        HStack(spacing: 10) {
            Text(title)
                .font(Theme.ui(12, .medium))
                .foregroundColor(.secondary)
                .frame(width: 62, alignment: .leading)
            Slider(value: value, in: 0...1)
                .controlSize(.small)
        }
    }
}

/// The theme editor for one profile, as the Profile menu shows it; it saves when it closes.
struct ThemeEditorPopover: View {
    @StateObject private var model: ThemeEditorModel
    let onError: (Error) -> Void

    init(profiles: ProfileManager, profileID: String, onError: @escaping (Error) -> Void) {
        _model = StateObject(wrappedValue: ThemeEditorModel(profiles: profiles, profileID: profileID))
        self.onError = onError
    }

    var body: some View {
        ThemeEditor(model: model)
            .onDisappear {
                do {
                    try model.commit()
                } catch {
                    onError(error)
                }
            }
    }
}
