import AppKit
import SwiftUI
import UsunCore

/// The welcome and import screen: starry Deep Space over the whole browser window with a
/// planet rim along its bottom, showing one step of an ImportFlowModel in a centred column.
/// Steps slide sideways; the background stays.
struct WelcomeCard: View {
    @ObservedObject var model: ImportFlowModel
    /// The content column's width.
    static let width: CGFloat = 640

    var body: some View {
        ZStack {
            Group {
                switch model.step {
                case .welcome: WelcomeStep(model: model)
                case .choose: ChooseStep(model: model)
                case .customize: CustomizeStep(model: model)
                case .importing: ImportingStep(model: model)
                case .done: DoneStep(model: model)
                case .yours: YoursStep(model: model)
                case .hello: HelloStep()
                }
            }
            .id(model.step)
            .transition(Theme.reduceMotion || model.sayingHello
                        ? .opacity : .push(from: model.movingBack ? .leading : .trailing))
            .frame(width: Self.width)
            .padding(.vertical, 40)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(WelcomeCardBackground())
        .clipped()
        .animation(Theme.reduceMotion ? nil : Theme.spring, value: model.step)
        .environment(\.colorScheme, .dark)
    }
}

// MARK: Background

/// Deep Space, a seeded starfield, and a planet horizon with a cyan → violet rim glow.
struct WelcomeCardBackground: View {
    var body: some View {
        GeometryReader { geo in
            let size = geo.size
            ZStack(alignment: .bottom) {
                RadialGradient(colors: [Color(hex: 0x1D2370), Theme.panel, Color(hex: 0x070B1F)],
                               center: UnitPoint(x: 0.5, y: 1.25), startRadius: 0,
                               endRadius: max(size.width, size.height) * 0.9)
                // Stars are laid out in a fixed 2400 × 1600 field from the top-left, so they
                // stay put while the window resizes or steps change.
                Canvas { context, size in
                    let field = CGSize(width: 2400, height: 1600)
                    var seed: UInt64 = 11
                    func next() -> Double {
                        seed = seed &* 6364136223846793005 &+ 1442695040888963407
                        return Double(seed >> 33) / Double(1 << 31)
                    }
                    for _ in 0..<520 {
                        let x = next() * field.width, y = next() * field.height, z = next()
                        guard x < size.width, y < size.height * 0.85 else { continue }
                        let r = z < 0.95 ? 0.5 + z * 0.6 : 1.4
                        let alpha = 0.15 + z * 0.6 * (1 - y / max(size.height, 1))
                        context.fill(Path(ellipseIn: CGRect(x: x, y: y, width: r * 2, height: r * 2)),
                                     with: .color(.white.opacity(alpha)))
                    }
                }
                // The planet: a wide ellipse whose top edge is the horizon.
                Ellipse()
                    .fill(Color(hex: 0x0C1035))
                    .overlay(Ellipse().strokeBorder(
                        LinearGradient(colors: [.clear, Theme.astralBlue, Theme.cosmicViolet, Theme.nebulaPurple, .clear],
                                       startPoint: .leading, endPoint: .trailing), lineWidth: 2))
                    .shadow(color: Theme.astralBlue.opacity(0.35), radius: 24, y: -8)
                    .shadow(color: Theme.cosmicViolet.opacity(0.25), radius: 60, y: -20)
                    .frame(width: size.width * 1.6, height: 420)
                    .offset(y: 420 - min(110, size.height * 0.14))
            }
            .frame(width: size.width, height: size.height)
            // Drawn by Metal: the planet's wide shadows and the gradients were drawn on the
            // CPU again at every step of a resize (bench-resize).
            .drawingGroup()
        }
        .allowsHitTesting(false)
    }
}

// MARK: Shared pieces

private struct CardTitle: View {
    let text: String
    var body: some View {
        Text(text).font(Theme.display(27.5)).foregroundColor(Theme.foreground)
    }
}

private struct CardSubtitle: View {
    let text: String
    var body: some View {
        Text(text).font(Theme.ui(16)).foregroundColor(Theme.muted)
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// The glowing pill-shaped primary button.
struct GlowButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(Theme.ui(17, .semibold))
            .foregroundColor(Theme.foreground)
            .padding(.horizontal, 30)
            .padding(.vertical, 12)
            .background(Capsule().fill(Theme.signature))
            .shadow(color: Theme.cosmicViolet.opacity(0.5), radius: 12)
            .opacity(configuration.isPressed ? 0.8 : 1)
    }
}

/// The secondary pill: a soft outline that lights up when hovered or pressed.
private struct QuietButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        QuietPill(configuration: configuration)
    }

    private struct QuietPill: View {
        let configuration: ButtonStyleConfiguration
        @State private var hovered = false

        var body: some View {
            let lit = hovered || configuration.isPressed
            configuration.label
                .font(Theme.ui(16, .medium))
                .foregroundColor(lit ? Theme.foreground : Theme.muted)
                .padding(.horizontal, 26)
                .padding(.vertical, 12)
                .background(Capsule().fill(Color.white.opacity(configuration.isPressed ? 0.12 : hovered ? 0.08 : 0.04)))
                .overlay(Capsule().strokeBorder(Color.white.opacity(lit ? 0.28 : 0.14)))
                .scaleEffect(configuration.isPressed ? 0.97 : 1)
                .contentShape(Capsule())
                .onHover { hovered = $0 }
                .animation(.easeOut(duration: 0.15), value: lit)
        }
    }
}

/// Step dots: Welcome, Bring your stuff over (and Importing), All set.
private struct StepDots: View {
    let index: Int
    var body: some View {
        HStack(spacing: 6) {
            ForEach(0..<3) { i in
                Capsule().fill(i == index ? Theme.astralBlue : Color.white.opacity(0.2))
                    .frame(width: i == index ? 20 : 7, height: 7)
            }
        }
        .accessibilityElement()
        .accessibilityLabel("Step \(index + 1) of 3")
    }
}

/// An Arc Space's emoji or symbol, else the first letter of its name.
struct ImportItemIcon: View {
    let stored: String?
    let name: String
    var size: CGFloat = 22

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 6).fill(Color.white.opacity(0.08))
            switch ProfileIcon(stored: stored ?? "") {
            case .emoji(let emoji): Text(emoji).font(.system(size: size * 0.6))
            case .symbol(let symbol): Image(systemName: symbol).font(.system(size: size * 0.5, weight: .medium))
            case .letter:
                Text(String(name.trimmingCharacters(in: .whitespaces).prefix(1)).uppercased())
                    .font(Theme.ui(size * 0.5, .semibold))
            }
        }
        .foregroundColor(Theme.foreground)
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

/// The browser's own app icon from macOS, or a plain globe when it isn't installed.
private struct BrowserIcon: View {
    let source: ImportSource

    /// Looked up once per browser (main thread); nil when it isn't installed.
    private static var cache: [ImportSource: NSImage?] = [:]

    private static func image(for source: ImportSource) -> NSImage? {
        if let cached = cache[source] { return cached }
        let image = NSWorkspace.shared.urlForApplication(withBundleIdentifier: source.bundleIdentifier)
            .map { NSWorkspace.shared.icon(forFile: $0.path) }
        cache[source] = .some(image)
        return image
    }

    var body: some View {
        if let image = Self.image(for: source) {
            Image(nsImage: image).resizable().frame(width: 60, height: 60)
        } else {
            Image(systemName: "globe").font(.system(size: 38)).foregroundColor(Theme.muted).frame(width: 60, height: 60)
        }
    }
}

// MARK: Make it yours (a fresh start)

/// The first Profile's colour, light or dark, icon and name, with a live sidebar preview.
private struct YoursStep: View {
    @ObservedObject var model: ImportFlowModel
    @FocusState private var nameFocused: Bool

    var body: some View {
        if let profile = model.yours {
            VStack(spacing: 0) {
                CardTitle(text: "Make it yours")
                CardSubtitle(text: "Pick a colour and an icon for your first Profile. You can change them any time.")
                    .multilineTextAlignment(.center).padding(.top, 6)
                HStack(alignment: .top, spacing: 28) {
                    SidebarPreview(profile: profile)
                    VStack(alignment: .leading, spacing: 18) {
                        section("Name") {
                            TextField("", text: binding(\.name), prompt: Text("Personal"))
                                .textFieldStyle(.plain).font(Theme.ui(16)).foregroundColor(Theme.foreground)
                                .focused($nameFocused)
                                .padding(.horizontal, 14).frame(height: 40)
                                .background(RoundedRectangle(cornerRadius: 10).fill(Color.white.opacity(0.06)))
                                .overlay(RoundedRectangle(cornerRadius: 10)
                                    .strokeBorder(nameFocused ? Theme.astralBlue.opacity(0.6) : Color.white.opacity(0.12)))
                                .onSubmit { model.keepYours() }
                        }
                        section("Colour") {
                            HStack(spacing: 10) {
                                ForEach(ProfilePalette.colors, id: \.self) { hex in
                                    let on = profile.color.lowercased() == hex
                                    Button { model.yours?.color = hex } label: {
                                        Circle().fill(Color(profileHex: hex)).frame(width: 26, height: 26)
                                            .overlay(Circle().stroke(Color.white, lineWidth: on ? 2.5 : 0).padding(-4))
                                            .shadow(color: Color(profileHex: hex).opacity(on ? 0.6 : 0), radius: 8)
                                            .contentShape(Circle())
                                    }
                                    .buttonStyle(.plain)
                                    .accessibilityLabel("Colour \(hex)")
                                    .accessibilityAddTraits(on ? .isSelected : [])
                                }
                            }
                            HStack(spacing: 8) {
                                appearance(.dark, "moon.stars", "Dark", profile)
                                appearance(.light, "sun.max", "Light", profile)
                            }
                            .padding(.top, 4)
                        }
                        section("Icon") {
                            LazyVGrid(columns: Array(repeating: GridItem(.fixed(36), spacing: 6), count: 8), spacing: 6) {
                                ForEach(ProfilePalette.icons, id: \.self) { icon in
                                    let on = profile.icon == icon
                                    Button { model.yours?.icon = icon } label: {
                                        Text(icon).font(.system(size: 19)).frame(width: 36, height: 36)
                                            .background(RoundedRectangle(cornerRadius: 9)
                                                .fill(on ? Theme.astralBlue.opacity(0.2) : Color.white.opacity(0.04)))
                                            .overlay(RoundedRectangle(cornerRadius: 9)
                                                .strokeBorder(on ? Theme.astralBlue.opacity(0.7) : .clear))
                                            .contentShape(Rectangle())
                                    }
                                    .buttonStyle(.plain)
                                    .accessibilityAddTraits(on ? .isSelected : [])
                                }
                            }
                        }
                    }
                    .frame(width: 330)
                }
                .padding(.top, 26)
                HStack {
                    Button("Skip") { model.finish() }.buttonStyle(QuietButtonStyle())
                    Spacer()
                    Button("Continue") { model.keepYours() }
                        .buttonStyle(GlowButtonStyle()).keyboardShortcut(.defaultAction)
                }
                .padding(.top, 28)
                StepDots(index: 2).padding(.top, 28)
            }
        }
    }

    private func binding(_ path: WritableKeyPath<ProfileRecord, String>) -> Binding<String> {
        Binding(get: { model.yours?[keyPath: path] ?? "" }, set: { model.yours?[keyPath: path] = $0 })
    }

    private func section<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title.uppercased()).font(Theme.ui(11, .semibold)).foregroundColor(Theme.muted).tracking(0.8)
            content()
        }
    }

    private func appearance(_ value: ThemeAppearance, _ symbol: String, _ title: String, _ profile: ProfileRecord) -> some View {
        let on = profile.appearance == value
        return Button { model.yours?.appearance = value } label: {
            HStack(spacing: 6) {
                Image(systemName: symbol).font(.system(size: 13, weight: .medium))
                Text(title).font(Theme.ui(13, .medium))
            }
            .foregroundColor(on ? Theme.foreground : Theme.muted)
            .padding(.horizontal, 14).frame(height: 32)
            .background(Capsule().fill(on ? Color.white.opacity(0.14) : Color.white.opacity(0.04)))
            .overlay(Capsule().strokeBorder(Color.white.opacity(on ? 0.3 : 0.1)))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// A small browser sidebar in the Profile's theme, as it will look.
private struct SidebarPreview: View {
    let profile: ProfileRecord

    var body: some View {
        let palette = profile.palette
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                ForEach([Color(hex: 0xFF5F57), Color(hex: 0xFEBC2E), Color(hex: 0x28C840)], id: \.self) {
                    Circle().fill($0).frame(width: 9, height: 9)
                }
            }
            RoundedRectangle(cornerRadius: 8).fill(palette.primaryText.color.opacity(0.10)).frame(height: 28)
                .overlay(alignment: .leading) {
                    Text("Search or enter address").font(Theme.ui(11)).foregroundColor(palette.secondaryText.color)
                        .padding(.leading, 10)
                }
            HStack(spacing: 8) {
                ProfileIconView(profile: profile, size: 15)
                Text(profile.name.isEmpty ? "Personal" : profile.name)
                    .font(Theme.ui(13, .semibold)).foregroundColor(palette.primaryText.color).lineLimit(1)
            }
            .padding(.top, 4)
            ForEach(0..<3) { i in
                HStack(spacing: 8) {
                    RoundedRectangle(cornerRadius: 3).fill(palette.primaryText.color.opacity(0.35)).frame(width: 12, height: 12)
                    RoundedRectangle(cornerRadius: 3).fill(palette.primaryText.color.opacity(0.22))
                        .frame(width: [96, 70, 84][i], height: 8)
                }
                .padding(.horizontal, 8).frame(height: 28, alignment: .leading)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 7).fill(palette.primaryText.color.opacity(i == 0 ? 0.14 : 0)))
            }
            Spacer(minLength: 0)
        }
        .padding(14)
        .frame(width: 210, height: 300)
        .background(ThemeFill(palette: palette, opaque: true))
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Color.white.opacity(0.15)))
        .shadow(color: Color(profileHex: profile.color).opacity(0.35), radius: 30)
        .animation(.easeOut(duration: 0.25), value: profile)
        .accessibilityHidden(true)
    }
}

// MARK: Hello (the first launch's goodbye)

/// "Hello, World" writing itself on in the signature gradient, a sheen passing over it,
/// then "Your browser is ready."
private struct HelloStep: View {
    @State private var reveal: CGFloat = 0
    @State private var settled = false
    @State private var showLine = false
    @State private var shine: CGFloat = -0.4

    private var hello: some View {
        Text("Hello, World").font(Theme.display(84)).fixedSize()
    }

    var body: some View {
        VStack(spacing: 20) {
            hello
                .foregroundStyle(LinearGradient(colors: [Theme.astralBlue, Theme.cosmicViolet, Theme.nebulaPurple],
                                                startPoint: .leading, endPoint: .trailing))
                .overlay {
                    GeometryReader { geo in
                        LinearGradient(colors: [.clear, .white.opacity(0.6), .clear], startPoint: .leading, endPoint: .trailing)
                            .frame(width: geo.size.width * 0.3)
                            .offset(x: geo.size.width * shine)
                    }
                    .mask(hello)
                }
                .shadow(color: Theme.cosmicViolet.opacity(0.55), radius: 34)
                .shadow(color: Theme.astralBlue.opacity(0.3), radius: 70)
                // Written on from the left, with a soft edge.
                .mask(alignment: .leading) {
                    GeometryReader { geo in
                        Rectangle().frame(width: geo.size.width * 1.3 * reveal).blur(radius: 16)
                    }
                }
                .blur(radius: settled ? 0 : 10)
                .scaleEffect(settled ? 1 : 0.94)
            Text("Your browser is ready.")
                .font(Theme.ui(19)).foregroundColor(Theme.muted)
                .opacity(showLine ? 1 : 0).offset(y: showLine ? 0 : 10)
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
        .onAppear {
            guard !Theme.reduceMotion else {
                reveal = 1; settled = true; showLine = true
                return
            }
            withAnimation(.easeOut(duration: 1.0)) { reveal = 1 }
            withAnimation(.spring(response: 0.9, dampingFraction: 0.85)) { settled = true }
            withAnimation(.easeInOut(duration: 1.0).delay(0.8)) { shine = 1.2 }
            withAnimation(.easeOut(duration: 0.6).delay(0.9)) { showLine = true }
        }
    }
}

// MARK: 1 · Welcome

private struct WelcomeStep: View {
    @ObservedObject var model: ImportFlowModel

    var body: some View {
        VStack(spacing: 0) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable().frame(width: 128, height: 128)
                .shadow(color: Theme.astralBlue.opacity(0.4), radius: 24)
                .shadow(color: Theme.nebulaPurple.opacity(0.3), radius: 44)
                .padding(.bottom, 24)
            CardTitle(text: "Welcome to Usun Browser")
            CardSubtitle(text: "A calm, private browser with your Profiles in a sidebar.\nNo accounts. No telemetry. Ads blocked.")
                .multilineTextAlignment(.center).padding(.top, 6)
            Button(model.foundNothing ? "Start browsing" : "Get started") { model.getStarted() }
                .buttonStyle(GlowButtonStyle()).keyboardShortcut(.defaultAction).padding(.top, 32)
            StepDots(index: 0).padding(.top, 28)
        }
        .frame(maxWidth: .infinity)
    }
}

// MARK: 2 · Bring your stuff over

private struct ChooseStep: View {
    @ObservedObject var model: ImportFlowModel

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            CardTitle(text: model.mode == .menu ? "Import from Another Browser" : "Bring your stuff over")
            if model.foundNothing {
                CardSubtitle(text: "No Arc, Chrome, Brave or Edge data was found on this Mac.").padding(.top, 6)
                HStack { Spacer(); Button("Close") { model.finish() }.buttonStyle(GlowButtonStyle()).keyboardShortcut(.cancelAction) }
                    .padding(.top, 22)
            } else {
                CardSubtitle(text: "Found on this Mac. Nothing leaves it.").padding(.top, 4)
                HStack(spacing: 14) {
                    ForEach(model.tiles) { tile in TileView(model: model, tile: tile) }
                }
                .padding(.top, 24)
                DataChips(model: model).padding(.top, 18)
                Button("Customize ›") { model.customize() }
                    .buttonStyle(.plain).font(Theme.ui(15)).foregroundColor(Theme.astralBlue).padding(.top, 8)
                ChooseFooter(model: model).padding(.top, 28)
            }
            if model.mode == .firstLaunch { HStack { Spacer(); StepDots(index: 1); Spacer() }.padding(.top, 28) }
        }
    }
}

private struct TileView: View {
    @ObservedObject var model: ImportFlowModel
    let tile: ImportTile

    var body: some View {
        let chosen = model.selection.isChosen(tile: tile)
        Button { model.toggle(tile: tile) } label: {
            VStack(spacing: 8) {
                BrowserIcon(source: tile.source)
                Text(tile.title).font(Theme.ui(16, .semibold)).foregroundColor(Theme.foreground)
                    .lineLimit(1).minimumScaleFactor(0.8)
                Text(tile.detail).font(Theme.ui(13.5)).foregroundColor(Theme.muted)
            }
            .frame(maxWidth: .infinity).padding(.vertical, 20).padding(.horizontal, 6)
            .background(RoundedRectangle(cornerRadius: 16).fill(chosen
                ? AnyShapeStyle(LinearGradient(colors: [Theme.astralBlue.opacity(0.14), Theme.cosmicViolet.opacity(0.10)],
                                               startPoint: .top, endPoint: .bottom))
                : AnyShapeStyle(Color.white.opacity(0.04))))
            .overlay(RoundedRectangle(cornerRadius: 16)
                .strokeBorder(chosen ? Theme.astralBlue.opacity(0.55) : Color.white.opacity(0.08)))
            .shadow(color: chosen ? Theme.astralBlue.opacity(0.25) : .clear, radius: 10)
            .overlay(alignment: .topTrailing) {
                if chosen {
                    Image(systemName: "checkmark.circle.fill").font(.system(size: 18))
                        .foregroundStyle(Theme.signature).padding(9)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(chosen ? .isSelected : [])
        .animation(Theme.crossFade, value: chosen)
    }
}

private struct DataChips: View {
    @ObservedObject var model: ImportFlowModel

    var body: some View {
        HStack(spacing: 8) {
            if model.offersTabs { chip("Tabs & Spaces", $model.options.tabs) }
            chip("Bookmarks", $model.options.bookmarks)
            chip("History", $model.options.history)
            chip("Logins", $model.options.cookies)
            chip("Passwords", $model.options.passwords)
        }
    }

    private func chip(_ title: String, _ isOn: Binding<Bool>) -> some View {
        Button { isOn.wrappedValue.toggle() } label: {
            Text(title).font(Theme.ui(14.5)).foregroundColor(isOn.wrappedValue ? Theme.foreground : Theme.muted)
                .padding(.horizontal, 14).padding(.vertical, 6)
                .background(Capsule().fill(isOn.wrappedValue ? Theme.astralBlue.opacity(0.15) : Color.white.opacity(0.05)))
                .overlay(Capsule().strokeBorder(isOn.wrappedValue ? Theme.astralBlue.opacity(0.45) : Color.white.opacity(0.1)))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isOn.wrappedValue ? .isSelected : [])
    }
}

private struct ChooseFooter: View {
    @ObservedObject var model: ImportFlowModel

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if !model.running.isEmpty {
                Text("Quit \(Self.list(model.running)), then try again.")
                    .font(Theme.ui(16, .medium)).foregroundColor(Theme.red)
            }
            HStack {
                Button(model.mode == .menu ? "Cancel" : "Start fresh") { model.startFresh() }
                    .buttonStyle(QuietButtonStyle())
                    .keyboardShortcut(model.mode == .menu ? .cancelAction : nil)
                Spacer()
                Button(model.importTitle) { model.start() }
                    .buttonStyle(GlowButtonStyle()).keyboardShortcut(.defaultAction)
                    .disabled(!model.canStart).opacity(model.canStart ? 1 : 0.45)
            }
        }
    }

    /// "Arc", "Arc and Chrome", "Arc, Chrome and Brave".
    static func list(_ names: [String]) -> String {
        guard names.count > 1 else { return names.first ?? "" }
        return names.dropLast().joined(separator: ", ") + " and " + names[names.count - 1]
    }
}

// MARK: 2b · Customize

private struct CustomizeStep: View {
    @ObservedObject var model: ImportFlowModel

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button("‹ Back") { model.back() }
                .buttonStyle(.plain).font(Theme.ui(15)).foregroundColor(Theme.astralBlue)
            CardTitle(text: "Choose what comes over").padding(.top, 6)
            CardSubtitle(text: "Each one becomes a Profile in Usun Browser.").padding(.top, 4)
            ScrollView {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(model.tiles) { tile in
                        Text(tile.title).font(Theme.ui(15.5, .semibold)).foregroundColor(Theme.foreground)
                            .padding(.top, 8).padding(.bottom, 2)
                        ForEach(tile.itemIDs, id: \.self) { id in
                            if let choice = model.choice(id) { ItemRow(model: model, choice: choice) }
                        }
                    }
                }
                .padding(.horizontal, 12).padding(.bottom, 8)
            }
            .frame(maxHeight: 340)
            .background(RoundedRectangle(cornerRadius: 16).fill(Color.white.opacity(0.04)))
            .padding(.top, 12)
            DataChips(model: model).padding(.top, 12)
            ChooseFooter(model: model).padding(.top, 28)
        }
    }
}

private struct ItemRow: View {
    @ObservedObject var model: ImportFlowModel
    let choice: ImportChoice

    var body: some View {
        Toggle(isOn: Binding(get: { model.selection.isChosen(item: choice.id) },
                             set: { model.set(item: choice.id, on: $0) })) {
            HStack(spacing: 9) {
                ImportItemIcon(stored: choice.arcIcon, name: choice.title, size: 26)
                Text(choice.title).font(Theme.ui(16)).foregroundColor(Theme.foreground)
                Spacer()
                Text(choice.subtitle).font(Theme.ui(13.5)).foregroundColor(Theme.muted)
            }
        }
        .toggleStyle(.switch).controlSize(.mini).tint(Theme.astralBlue)
        .padding(.vertical, 3)
    }
}

// MARK: 3 · Importing

private struct ImportingStep: View {
    @ObservedObject var model: ImportFlowModel

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            CardTitle(text: "Bringing it over…")
            ScrollView {
                VStack(spacing: 7) {
                    ForEach(model.importing, id: \.id) { choice in ProgressRow(model: model, choice: choice) }
                }
            }
            .frame(maxHeight: 360).padding(.top, 18)
            if model.options.cookies || model.options.passwords {
                (Text("🔑 macOS asks once per browser for its “Safe Storage” key. Click ")
                    + Text("Always Allow").bold() + Text(" to bring your logins and passwords."))
                    .font(Theme.ui(14.5)).foregroundColor(Theme.muted)
                    .padding(10).frame(maxWidth: .infinity, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: 9).fill(Theme.astralBlue.opacity(0.07)))
                    .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(Theme.astralBlue.opacity(0.25)))
                    .padding(.top, 12)
            }
            HStack {
                Spacer()
                Button(model.isStopping ? (model.summary != nil ? "Stopped" : "Stopping…") : "Stop") { model.stop() }
                    .buttonStyle(QuietButtonStyle()).disabled(model.isStopping || model.summary != nil)
            }
            .padding(.top, 16)
            if model.mode == .firstLaunch { HStack { Spacer(); StepDots(index: 1); Spacer() }.padding(.top, 12) }
        }
    }
}

private struct ProgressRow: View {
    @ObservedObject var model: ImportFlowModel
    let choice: ImportChoice

    var body: some View {
        let stage = model.stages[choice.id] ?? .waiting
        let problems = model.result(for: choice.id)?.problems ?? []
        HStack(spacing: 10) {
            ImportItemIcon(stored: choice.arcIcon, name: choice.title)
            VStack(alignment: .leading, spacing: 3) {
                Text(choice.title).font(Theme.ui(16)).foregroundColor(Theme.foreground)
                Text(model.status(for: choice.id)).font(Theme.ui(13.5))
                    .foregroundColor(model.isFailure(choice.id) ? Theme.red : Theme.muted).lineLimit(1)
                ForEach(Array(problems.enumerated()), id: \.offset) { _, problem in
                    Text(problem).font(Theme.ui(13.5)).foregroundColor(Theme.red)
                        .fixedSize(horizontal: false, vertical: true)
                        .textSelection(.enabled)
                }
                if stage.isRunning {
                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
                            Capsule().fill(Color.white.opacity(0.08))
                            Capsule().fill(Theme.signature).frame(width: geo.size.width * stage.progress)
                                .shadow(color: Theme.astralBlue, radius: 4)
                        }
                    }
                    .frame(height: 3)
                    .animation(.easeOut(duration: 0.3), value: stage.progress)
                }
            }
            Spacer(minLength: 0)
            if stage.isRunning {
                ProgressView().controlSize(.small)
            } else if stage == .done {
                Image(systemName: "checkmark").font(.system(size: 15, weight: .bold)).foregroundColor(Theme.astralBlue)
            }
        }
        .padding(.horizontal, 14).padding(.vertical, 11)
        .background(RoundedRectangle(cornerRadius: 10).fill(Color.white.opacity(0.04)))
        .opacity(stage == .waiting && model.summary == nil ? 0.45 : 1)
    }
}

// MARK: 4 · All set

private struct DoneStep: View {
    @ObservedObject var model: ImportFlowModel

    var body: some View {
        let summary = model.summary ?? ImportSummary()
        let totals = ImportTotals(summary: summary)
        let created = model.importing.filter { !(model.result(for: $0.id)?.profileID.isEmpty ?? true) }
        let problems = summary.profiles.flatMap { profile in profile.problems.map { "\(profile.name): \($0)" } }
        VStack(spacing: 0) {
            CardTitle(text: totals.profiles > 0 ? "You're all set" : "Nothing came over").padding(.top, 6)
            CardSubtitle(text: Self.subtitle(profiles: totals.profiles)).padding(.top, 6)
            HStack(spacing: 10) {
                ForEach(created.prefix(6), id: \.id) { choice in
                    CreatedProfileIcon(model: model, choice: choice)
                }
            }
            .padding(.top, 16)
            VStack(spacing: 4) {
                if !totals.line.isEmpty { Text(totals.line).foregroundColor(Theme.foreground.opacity(0.85)) }
                if summary.stopped { Text("Stopped: the rest was not imported.") }
                if totals.savedPasswords > 0, !model.options.passwords {
                    Text("Saved passwords were left out. Settings › Passwords can still import them.")
                }
                if model.options.cookies && totals.profiles > 0 {
                    Text("Some sites (Google, banks) may ask you to sign in again.")
                }
            }
            .font(Theme.ui(15)).foregroundColor(Theme.muted)
            .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
            .padding(.top, 14)
            if !problems.isEmpty {
                ScrollView {
                    VStack(spacing: 4) {
                        ForEach(Array(problems.enumerated()), id: \.offset) { _, problem in
                            Text(problem).foregroundColor(Theme.red).textSelection(.enabled)
                        }
                    }
                    .font(Theme.ui(15))
                    .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity)
                }
                .frame(maxHeight: 170)
                .padding(.top, 6)
            }
            Button("Start browsing") { model.finish() }
                .buttonStyle(GlowButtonStyle()).keyboardShortcut(.defaultAction).padding(.top, 20)
            if model.mode == .firstLaunch { StepDots(index: 2).padding(.top, 28) }
        }
        .frame(maxWidth: .infinity)
    }

    static func subtitle(profiles: Int) -> String {
        switch profiles {
        case 0: return "No Profiles were added."
        case 1: return "1 Profile is in your sidebar."
        default: return "\(profiles) Profiles are in your sidebar. Swipe between them."
        }
    }
}

/// An imported Profile's own icon in a glowing 40 pt tile; the item's icon if the Profile is gone.
private struct CreatedProfileIcon: View {
    @ObservedObject var model: ImportFlowModel
    let choice: ImportChoice

    var body: some View {
        Group {
            if let profile = model.createdProfile(for: choice.id) {
                ZStack {
                    RoundedRectangle(cornerRadius: 6).fill(Color.white.opacity(0.08))
                    ProfileIconView(profile: profile, size: 30)
                        // Light text on the dark card, whatever the Profile's theme.
                        .environment(\.themePalette, profile.palette.hasLightText ? profile.palette : .fallback)
                }
                .frame(width: 56, height: 56)
                .accessibilityHidden(true)
            } else {
                ImportItemIcon(stored: choice.arcIcon, name: choice.title, size: 56)
            }
        }
        .shadow(color: Theme.astralBlue.opacity(0.3), radius: 10)
    }
}
