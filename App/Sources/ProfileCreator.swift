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
                    .background(
                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                            .fill(Color(profileHex: creator.color).opacity(creator.trimmedName.isEmpty ? 0.45 : 1))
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
        .background(ThemeFill(palette: palette, opaque: true).ignoresSafeArea())
        .onExitCommand { creator.close() }
        .onAppear { DispatchQueue.main.async { nameFocused = true } }
    }

    private func create() {
        guard !creator.trimmedName.isEmpty else { return }
        onCreate()
    }

    /// Three cards fanned out, as in Arc's picture: life, work, projects.
    private var header: some View {
        VStack(spacing: 10) {
            ZStack {
                card("leaf.fill", .green).rotationEffect(.degrees(-12)).offset(x: -22, y: 3)
                card("book.closed.fill", .orange).rotationEffect(.degrees(12)).offset(x: 22, y: 3)
                card("laptopcomputer", .gray)
            }
            .frame(height: 50)
            Text("Create a Profile")
                .font(Theme.display(17))
                .foregroundColor(palette.primaryText.color)
                .padding(.top, 6)
            Text("Separate your tabs for life,\nwork, projects, and more.")
                .font(Theme.ui(13))
                .multilineTextAlignment(.center)
                .foregroundColor(palette.primaryText.color.opacity(0.85))
        }
    }

    private func card(_ symbol: String, _ tint: Color) -> some View {
        RoundedRectangle(cornerRadius: 6, style: .continuous)
            .fill(Color.white)
            .frame(width: 36, height: 44)
            .overlay(Image(systemName: symbol).font(.system(size: 16)).foregroundColor(tint))
            .shadow(color: .black.opacity(0.25), radius: 3, y: 1)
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

    private var themeRow: some View {
        VStack(alignment: .leading, spacing: 12) {
            Button {
                withAnimation(Theme.spring) { creator.showingTheme.toggle() }
            } label: {
                HStack(spacing: 10) {
                    Image(systemName: "paintbrush.pointed.fill")
                        .font(.system(size: 13))
                        .foregroundColor(palette.secondaryText.color)
                        .frame(width: 24)
                    Text("Choose a Theme")
                        .font(Theme.ui(14, .medium))
                        .foregroundColor(palette.primaryText.color)
                    Spacer()
                    Image(systemName: "chevron.down")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundColor(palette.secondaryText.color)
                        .rotationEffect(.degrees(creator.showingTheme ? 180 : 0))
                }
                .frame(height: 40)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if creator.showingTheme {
                HStack(spacing: 8) {
                    ForEach(ProfilePalette.colors, id: \.self) { candidate in
                        Button { creator.color = candidate } label: {
                            Circle()
                                .fill(Color(profileHex: candidate))
                                .frame(width: 18, height: 18)
                                .overlay(
                                    Circle()
                                        .stroke(palette.primaryText.color,
                                                lineWidth: creator.color.lowercased() == candidate ? 2 : 0)
                                        .padding(-3)
                                )
                        }
                        .buttonStyle(.plain)
                    }
                }
                Picker("", selection: $creator.appearance) {
                    Text("Light").tag(ThemeAppearance.light)
                    Text("Dark").tag(ThemeAppearance.dark)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                ThemeSliders(intensity: $creator.intensity, grain: $creator.grain)
                    .padding(.bottom, 10)
            }
        }
        .padding(.horizontal, 10)
        .background(row)
    }

    private var row: some View {
        RoundedRectangle(cornerRadius: 9, style: .continuous).fill(palette.hover.color)
    }
}
