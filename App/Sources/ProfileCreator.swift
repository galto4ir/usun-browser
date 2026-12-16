import AppKit
import SwiftUI
import UsunCore

/// "Create a Profile", in the sidebar itself (as Arc's "Create a Space"): what is being
/// chosen, per window. The panel shows while `isOpen`.
final class ProfileCreator: ObservableObject {
    @Published private(set) var isOpen = false
    @Published var name = ""
    @Published var icon = ProfilePalette.icons[0]
    @Published var color = ProfilePalette.colors[0]
    @Published var appearance = ProfileTheme.newProfile.appearance
    @Published var intensity = ProfileTheme.newProfile.intensity
    @Published var grain = ProfileTheme.newProfile.grain
    @Published var showingTheme = false

    /// Starts afresh, with an icon and colour no profile uses yet.
    func open(existing: [ProfileRecord]) {
        let suggestion = ProfilePalette.suggestion(existing: existing)
        name = ""
        icon = suggestion.icon
        color = suggestion.color
        appearance = ProfileTheme.newProfile.appearance
        intensity = ProfileTheme.newProfile.intensity
        grain = ProfileTheme.newProfile.grain
        showingTheme = false
        isOpen = true
    }

    func close() { isOpen = false }

    var trimmedName: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }
    var theme: ProfileTheme { ProfileTheme(appearance: appearance, intensity: intensity, grain: grain) }

    /// The profile as it would be: the panel is drawn in its theme.
    var preview: ProfileRecord {
        ProfileRecord(id: "", name: trimmedName.isEmpty ? "Profile" : trimmedName, icon: icon, color: color,
                      position: 0, appearance: appearance, intensity: intensity, grain: grain)
    }
}

/// The panel: a picture, the title and a line about profiles, the name with its icon, the
/// theme (folded until asked for), and Create Profile / Cancel at the bottom. Drawn in the
/// theme being chosen, so it shows before the profile exists.
struct CreateProfilePanel: View {
    @ObservedObject var creator: ProfileCreator
    let onCreate: () -> Void

    @FocusState private var nameFocused: Bool
    @State private var choosingIcon = false

    private var palette: ThemePalette { creator.preview.palette }

    var body: some View {
        VStack(spacing: 0) {
            ScrollView(showsIndicators: false) {
                VStack(spacing: 10) {
                    header
                        .padding(.top, 28)
                        .padding(.bottom, 14)
                    nameRow
                    themeRow
                }
                .padding(.horizontal, 2)
            }
            Spacer(minLength: 12)
            Button(action: create) {
                Text("Create Profile")
                    .font(Theme.ui(14, .semibold))
                    .foregroundColor(.white.opacity(creator.trimmedName.isEmpty ? 0.55 : 1))
                    .frame(maxWidth: .infinity)
                    .frame(height: 36)
                    // Brand primary button: the signature gradient.
                    .background(
                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                            .fill(Theme.signature)
                            .opacity(creator.trimmedName.isEmpty ? 0.45 : 1)
                    )
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(creator.trimmedName.isEmpty)
            Button("Cancel") { creator.close() }
                .buttonStyle(.plain)
                .font(Theme.ui(13, .medium))
                .foregroundColor(palette.secondaryText.color)
                .padding(.vertical, 10)
        }
        .padding(.horizontal, 6)
        .environment(\.themePalette, palette)
        // Clear: the window's glass (CreatorGlass) shows through, as in Arc.
        .onExitCommand { creator.close() }
        .onAppear { DispatchQueue.main.async { nameFocused = true } }
    }

    private func create() {
        guard !creator.trimmedName.isEmpty else { return }
        onCreate()
    }

    /// The USUN mark (the app icon: Mercury and its four-point star), Sora title, Inter line.
    private var header: some View {
        VStack(spacing: 10) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .interpolation(.high)
                .frame(width: 72, height: 72)
                .shadow(color: Theme.astralBlue.opacity(0.35), radius: 14, y: 2)
            Text("Create a Profile")
                .font(Theme.display(18))
                .foregroundColor(palette.primaryText.color)
                .padding(.top, 4)
            Text("Separate your tabs for life,\nwork, projects, and more.")
                .font(Theme.ui(13))
                .multilineTextAlignment(.center)
                .foregroundColor(palette.primaryText.color.opacity(0.8))
        }
    }

    private var nameRow: some View {
        HStack(spacing: 8) {
            Button { choosingIcon.toggle() } label: {
                ProfileIconView(profile: creator.preview, size: 14)
                    .frame(width: 24, height: 24)
                    .overlay(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .strokeBorder(palette.secondaryText.color.opacity(0.6),
                                          style: StrokeStyle(lineWidth: 1, dash: [2, 2]))
                    )
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Choose an icon")
            .popover(isPresented: $choosingIcon, arrowEdge: .bottom) { iconGrid }
            TextField("Profile name…", text: $creator.name)
                .textFieldStyle(.plain)
                .font(Theme.ui(14))
                .foregroundColor(palette.primaryText.color)
                .focused($nameFocused)
                .onSubmit(create)
        }
        .padding(.horizontal, 10)
        .frame(height: 40)
        .background(row)
    }

    private var iconGrid: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.fixed(30), spacing: 4), count: 8), spacing: 4) {
            ForEach(ProfilePalette.icons, id: \.self) { candidate in
                Button {
                    creator.icon = candidate
                    choosingIcon = false
                } label: {
                    Text(candidate)
                        .font(.system(size: 17))
                        .frame(width: 30, height: 30)
                        .background(
                            RoundedRectangle(cornerRadius: 6)
                                .fill(Color.primary.opacity(creator.icon == candidate ? 0.15 : 0))
                        )
                }
                .buttonStyle(.plain)
            }
        }
        .padding(10)
    }

    /// "Choose a Theme": a row that opens the theme picker beside the sidebar, as in Arc.
    private var themeRow: some View {
        Button { creator.showingTheme.toggle() } label: {
            HStack(spacing: 10) {
                Image(systemName: "paintbrush.pointed.fill")
                    .font(.system(size: 13))
                    .foregroundColor(palette.secondaryText.color)
                    .frame(width: 24)
                Text("Choose a Theme")
                    .font(Theme.ui(14, .medium))
                    .foregroundColor(palette.primaryText.color)
                    .lineLimit(1)
                    .fixedSize()
                Spacer()
                Circle()
                    .fill(Color(profileHex: creator.color))
                    .frame(width: 14, height: 14)
                    .overlay(Circle().stroke(Color.white.opacity(0.5), lineWidth: 1))
            }
            .padding(.horizontal, 10)
            .frame(height: 40)
            .background(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(palette.hover.color.opacity(creator.showingTheme ? 1.6 : 1))
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .popover(isPresented: $creator.showingTheme, arrowEdge: .trailing) {
            CreatorThemePicker(creator: creator)
        }
    }

    private var row: some View {
        RoundedRectangle(cornerRadius: 9, style: .continuous).fill(palette.hover.color)
    }
}

/// The theme picker beside the sidebar, as Arc's: Light / Dark at the top, a preview of the
/// profile's colour with its grain, the palette's colours and any colour, and the Intensity
/// and Grain sliders. The panel behind follows every change.
private struct CreatorThemePicker: View {
    @ObservedObject var creator: ProfileCreator

    private var colorBinding: Binding<Color> {
        Binding(
            get: { Color(profileHex: creator.color) },
            set: { if let hex = NSColor($0).usingColorSpace(.sRGB).map(ThemeEditor.hex) { creator.color = hex } }
        )
    }

    var body: some View {
        VStack(spacing: 14) {
            ZStack(alignment: .top) {
                ThemeFill(palette: creator.preview.palette, opaque: true)
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .strokeBorder(Color.white.opacity(0.12), lineWidth: 1)
                    )
                HStack(spacing: 6) {
                    appearanceButton(.light, "sun.max")
                    appearanceButton(.dark, "moon.stars")
                }
                .padding(10)
                Text("Pick a colour for this profile")
                    .font(Theme.ui(13, .medium))
                    .foregroundColor(creator.preview.palette.primaryText.color)
                    .frame(maxHeight: .infinity)
            }
            .frame(height: 170)

            HStack(spacing: 8) {
                ForEach(ProfilePalette.colors, id: \.self) { candidate in
                    Button { creator.color = candidate } label: {
                        Circle()
                            .fill(Color(profileHex: candidate))
                            .frame(width: 22, height: 22)
                            .overlay(
                                Circle()
                                    .stroke(Color.primary, lineWidth: creator.color.lowercased() == candidate ? 2 : 0)
                                    .padding(-3)
                            )
                    }
                    .buttonStyle(.plain)
                }
                ColorPicker("", selection: colorBinding, supportsOpacity: false)
                    .labelsHidden()
                    .help("Any colour")
            }

            ThemeSliders(intensity: $creator.intensity, grain: $creator.grain)
        }
        .padding(14)
        .frame(width: 300)
    }

    private func appearanceButton(_ appearance: ThemeAppearance, _ symbol: String) -> some View {
        let selected = creator.appearance == appearance
        return Button { creator.appearance = appearance } label: {
            Image(systemName: symbol)
                .font(.system(size: 14, weight: .medium))
                .foregroundColor(creator.preview.palette.primaryText.color.opacity(selected ? 1 : 0.6))
                .frame(width: 32, height: 28)
                .background(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(Color.white.opacity(selected ? 0.18 : 0))
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(appearance == .light ? "Light" : "Dark")
    }
}

/// The whole window while "Create a Profile" is open, as in Arc: frosted glass (the desktop
/// blurred behind the window) in the theme being chosen, over the page, which fades out.
struct CreatorGlass: View {
    @ObservedObject var creator: ProfileCreator

    var body: some View {
        ZStack {
            Vibrancy()
            ThemeFill(palette: creator.preview.palette)
        }
        .ignoresSafeArea()
        .animation(Theme.crossFade, value: creator.color)
        .animation(Theme.crossFade, value: creator.appearance)
    }
}
