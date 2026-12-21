import AppKit
import SwiftUI
import UsunCore

/// "Create a Profile" or "Edit Profile", in the sidebar itself (as Arc's "Create a Space"):
/// what is being chosen, per window. The panel shows while `isOpen`.
final class ProfileCreator: ObservableObject {
    @Published private(set) var isOpen = false
    /// The profile being edited; nil while creating one.
    @Published private(set) var editingID: String?
    /// Edit Profile: whether Delete Profile is offered (not for the last profile).
    @Published private(set) var canDelete = false
    var isEditing: Bool { editingID != nil }
    @Published var name = ""
    @Published var icon = ProfilePalette.icons[0]
    @Published var color = ProfileRecord.firstProfile.color
    @Published var appearance = ProfileTheme.firstProfile.appearance
    @Published var intensity = ProfileTheme.firstProfile.intensity
    @Published var grain = ProfileTheme.firstProfile.grain
    @Published var glass = ProfileTheme.firstProfile.glass
    @Published var showingTheme = false

    /// Starts afresh in the USUN look (Cosmic Violet, dark, a light tint, no grain, full
    /// glass), with an icon no profile uses yet.
    func open(existing: [ProfileRecord]) {
        let suggestion = ProfilePalette.suggestion(existing: existing)
        let look = ProfileTheme.firstProfile
        name = ""
        icon = suggestion.icon
        color = ProfileRecord.firstProfile.color
        appearance = look.appearance
        intensity = look.intensity
        grain = look.grain
        glass = look.glass
        showingTheme = false
        editingID = nil
        canDelete = false
        isOpen = true
    }

    /// Edit Profile: the same panel, filled in with `record`.
    func open(editing record: ProfileRecord, canDelete: Bool) {
        name = record.name
        icon = record.icon
        color = record.color
        appearance = record.appearance
        intensity = record.intensity
        grain = record.grain
        glass = record.glass
        showingTheme = false
        editingID = record.id
        self.canDelete = canDelete
        isOpen = true
    }

    func close() { isOpen = false }

    var trimmedName: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }
    var theme: ProfileTheme { ProfileTheme(appearance: appearance, intensity: intensity, grain: grain, glass: glass) }

    /// The profile as it would be: the panel is drawn in its theme.
    var preview: ProfileRecord {
        ProfileRecord(id: "", name: trimmedName.isEmpty ? "Profile" : trimmedName, icon: icon, color: color,
                      position: 0, appearance: appearance, intensity: intensity, grain: grain, glass: glass)
    }
}

/// The panel: a picture, the title and a line about profiles, the name with its icon, the
/// theme (folded until asked for), and Create Profile / Cancel at the bottom. Drawn in the
/// theme being chosen, so it shows before the profile exists.
struct CreateProfilePanel: View {
    @ObservedObject var creator: ProfileCreator
    let onCreate: () -> Void
    /// Edit Profile's Delete Profile…
    var onDelete: () -> Void = {}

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
                Text(creator.isEditing ? "Save" : "Create Profile")
                    .font(Theme.ui(14, .semibold))
                    .foregroundColor(Color.white.opacity(creator.trimmedName.isEmpty ? 0.55 : 1))
                    .frame(maxWidth: .infinity)
                    .frame(height: 36)
                    // The logo's deep blue, solid.
                    .background(
                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                            .fill(Theme.logoBlue)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                            .strokeBorder(Color.white.opacity(0.14), lineWidth: 1)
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
            if creator.isEditing, creator.canDelete {
                Button("Delete Profile…", action: onDelete)
                    .buttonStyle(.plain)
                    .font(Theme.ui(12.5, .medium))
                    .foregroundColor(Theme.red.opacity(0.9))
                    .padding(.bottom, 10)
            }
        }
        .padding(.horizontal, 6)
        .environment(\.themePalette, palette)
        // Frosted glass across the sidebar, in the theme being chosen (as in Arc).
        .background(CreatorGlass(creator: creator).allowsHitTesting(false))
        .onExitCommand { creator.close() }
        .onAppear { DispatchQueue.main.async { nameFocused = true } }
    }

    private func create() {
        guard !creator.trimmedName.isEmpty else { return }
        onCreate()
    }

    /// The USUN mark (the app icon: Mercury and its four-point star), or the profile's own
    /// icon when editing; Sora title, Inter line.
    private var header: some View {
        VStack(spacing: 10) {
            if creator.isEditing {
                ProfileIconView(profile: creator.preview, size: 34)
                    .frame(width: 72, height: 72)
                    .background(RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .fill(Color(profileHex: creator.color).opacity(0.25)))
                    .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .strokeBorder(Color.white.opacity(0.18)))
                    .shadow(color: Color(profileHex: creator.color).opacity(0.45), radius: 14, y: 2)
            } else {
                Image(nsImage: NSApp.applicationIconImage)
                    .resizable()
                    .interpolation(.high)
                    .frame(width: 72, height: 72)
                    .shadow(color: Theme.astralBlue.opacity(0.35), radius: 14, y: 2)
            }
            Text(creator.isEditing ? "Edit Profile" : "Create a Profile")
                .font(Theme.display(18))
                .foregroundColor(palette.primaryText.color)
                .padding(.top, 4)
            Text(creator.isEditing ? "Change its name, icon\nand theme." : "Separate your tabs for life,\nwork, projects, and more.")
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

/// The theme picker beside the sidebar, as Arc's: a dotted pad to tap or drag on for any
/// colour (hue across, strength down) with a ring at the chosen one, Light / Dark at its
/// top, the palette's colours below, and the Intensity and Grain sliders. The panel behind
/// follows every change.
private struct CreatorThemePicker: View {
    @ObservedObject var creator: ProfileCreator

    var body: some View {
        VStack(spacing: 14) {
            ColourPad(creator: creator)
                .frame(height: 190)

            HStack(spacing: 0) {
                ForEach(ProfilePalette.colors, id: \.self) { candidate in
                    Button { creator.color = candidate } label: {
                        Circle()
                            .fill(Color(profileHex: candidate))
                            .frame(width: 20, height: 20)
                            .overlay(
                                Circle()
                                    .stroke(Color.primary, lineWidth: creator.color.lowercased() == candidate ? 2 : 0)
                                    .padding(-3)
                            )
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.plain)
                }
            }

            ThemeSliders(intensity: $creator.intensity, grain: $creator.grain, glass: $creator.glass)
                .tint(Color(profileHex: creator.color))
        }
        .padding(14)
        .frame(width: 290)
        // Dark, as Arc's (and so the white rings show).
        .preferredColorScheme(.dark)
    }
}

/// Tap or drag anywhere for a colour: hue from left to right, from strong at the top to
/// soft at the bottom. A white ring marks the chosen colour.
private struct ColourPad: View {
    @ObservedObject var creator: ProfileCreator
    @State private var touched = false

    private static let minSaturation = 0.25

    var body: some View {
        GeometryReader { proxy in
            let size = proxy.size
            ZStack(alignment: .top) {
                ThemeFill(palette: creator.preview.palette, opaque: true)
                DotGrid().fill(Color.white.opacity(0.14))
                HStack(spacing: 6) {
                    appearanceButton(.light, "sun.max")
                    appearanceButton(.dark, "moon.stars")
                }
                .padding(10)
                .zIndex(1)
                if !touched {
                    Text("Tap or drag to pick a colour")
                        .font(Theme.ui(12, .medium))
                        .foregroundColor(creator.preview.palette.primaryText.color.opacity(0.8))
                        .frame(maxHeight: .infinity, alignment: .bottom)
                        .padding(.bottom, 10)
                        .allowsHitTesting(false)
                }
                Circle()
                    .fill(Color(profileHex: creator.color))
                    .frame(width: 22, height: 22)
                    .overlay(Circle().stroke(Color.white, lineWidth: 3))
                    .shadow(color: .black.opacity(0.35), radius: 3, y: 1)
                    .position(point(in: size))
                    .allowsHitTesting(false)
            }
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.12), lineWidth: 1)
            )
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { pick(at: $0.location, in: size) }
            )
        }
    }

    private func pick(at location: CGPoint, in size: CGSize) {
        touched = true
        let x = min(max(location.x / max(size.width, 1), 0), 1)
        let y = min(max(location.y / max(size.height, 1), 0), 1)
        let saturation = 1 - y * (1 - Self.minSaturation)
        let color = NSColor(hue: x * 0.999, saturation: saturation, brightness: 0.95, alpha: 1)
        if let srgb = color.usingColorSpace(.sRGB) { creator.color = ThemeEditor.hex(srgb) }
    }

    /// Where the chosen colour sits on the pad.
    private func point(in size: CGSize) -> CGPoint {
        var hue: CGFloat = 0, saturation: CGFloat = 0, brightness: CGFloat = 0, alpha: CGFloat = 0
        NSColor(Color(profileHex: creator.color)).usingColorSpace(.sRGB)?
            .getHue(&hue, saturation: &saturation, brightness: &brightness, alpha: &alpha)
        let y = (1 - min(max(saturation, Self.minSaturation), 1)) / (1 - Self.minSaturation)
        let inset: CGFloat = 14
        return CGPoint(x: inset + hue * (size.width - 2 * inset),
                       y: inset + y * (size.height - 2 * inset))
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

/// A grid of small dots (the pad's texture, as in Arc).
private struct DotGrid: Shape {
    var spacing: CGFloat = 8

    func path(in rect: CGRect) -> Path {
        var path = Path()
        var y = spacing / 2
        while y < rect.height {
            var x = spacing / 2
            while x < rect.width {
                path.addEllipse(in: CGRect(x: x - 0.75, y: y - 0.75, width: 1.5, height: 1.5))
                x += spacing
            }
            y += spacing
        }
        return path
    }
}

/// The sidebar while "Create a Profile" is open, as in Arc: frosted glass (the desktop
/// blurred behind the window) in the theme being chosen.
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
