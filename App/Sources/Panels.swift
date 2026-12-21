import SwiftUI

/// A small filled button in the signature gradient (brand primary button).
struct UsunButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(Theme.ui(13, .semibold))
            .foregroundColor(Theme.foreground)
            .padding(.horizontal, 14)
            .padding(.vertical, 6)
            .background(
                RoundedRectangle(cornerRadius: 7)
                    .fill(Theme.signature)
                    .opacity(configuration.isPressed ? 0.75 : 1)
            )
    }
}

/// "Report this crash" under the crash screen's Reload: quiet until hovered.
private struct ReportCrashLink: View {
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: "paperplane").font(.system(size: 12, weight: .semibold))
                Text("Report this crash").font(Theme.ui(13, .medium))
            }
            .foregroundColor(hovering ? Theme.astralBlue : Theme.muted)
            .padding(.horizontal, 12).padding(.vertical, 6)
            .background(Capsule().fill(Color.white.opacity(hovering ? 0.08 : 0)))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .animation(.easeOut(duration: 0.15), value: hovering)
        .help("Opens a GitHub issue filled in with the app version and the site's address. "
            + "You see everything before you send it.")
    }
}

/// Shown over a tab whose page crashed (spec §9).
struct CrashedTabPanel: View {
    /// false: draws nothing (a pane's panel waiting for a crash).
    var isShown = true
    let onReload: () -> Void
    /// Opens a pre-filled GitHub issue; nil hides the link (the page was ended on purpose).
    var onReport: (() -> Void)?

    var body: some View {
        if isShown { content }
    }

    private var content: some View {
        ZStack {
            WelcomeCardBackground()
            VStack(spacing: 0) {
                CrackedPlanet()
                    .frame(width: 260, height: 190)
                Text("This page crashed")
                    .font(Theme.display(34)).foregroundColor(Theme.foreground)
                    .padding(.top, 18)
                Text("Its process stopped unexpectedly.\nYour other tabs are fine.")
                    .font(Theme.ui(16)).foregroundColor(Theme.muted)
                    .multilineTextAlignment(.center).lineSpacing(3)
                    .padding(.top, 10)
                Button("Reload", action: onReload)
                    .buttonStyle(GlowButtonStyle())
                    .padding(.top, 30)
                Text("or press ⌘R").font(Theme.ui(12.5)).foregroundColor(Theme.muted.opacity(0.75))
                    .padding(.top, 12)
                if let onReport {
                    ReportCrashLink(action: onReport)
                        .padding(.top, 26)
                }
            }
            .padding(.bottom, 70)
        }
        .environment(\.colorScheme, .dark)
    }
}

/// A night-side planet with a glowing crack, a dashed orbit and a star drifting off,
/// floating gently (still with Reduce Motion).
private struct CrackedPlanet: View {
    @State private var drift = false

    var body: some View {
        ZStack {
            Ellipse()
                .stroke(style: StrokeStyle(lineWidth: 1.2, dash: [3, 7]))
                .foregroundColor(Theme.astralBlue.opacity(0.4))
                .frame(width: 240, height: 66)
                .rotationEffect(.degrees(-14))
            Circle()
                .fill(RadialGradient(colors: [Color(hex: 0x3A4699), Color(hex: 0x151B4D), Color(hex: 0x070B1F)],
                                     center: UnitPoint(x: 0.35, y: 0.3), startRadius: 4, endRadius: 80))
                .overlay(Circle().strokeBorder(
                    LinearGradient(colors: [Theme.astralBlue.opacity(0.85), Theme.cosmicViolet.opacity(0.6), .clear],
                                   startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 1.5))
                .overlay(Crack().stroke(Theme.signature, style: StrokeStyle(lineWidth: 2.4, lineCap: .round, lineJoin: .round))
                    .shadow(color: Theme.astralBlue.opacity(0.9), radius: 6))
                .frame(width: 112, height: 112)
                .shadow(color: Theme.cosmicViolet.opacity(0.45), radius: 40)
            Image(systemName: "sparkle")
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(Theme.signature)
                .shadow(color: Theme.astralBlue.opacity(0.8), radius: 8)
                .rotationEffect(.degrees(drift ? 25 : -10))
                .offset(x: drift ? 112 : 100, y: drift ? -52 : -40)
        }
        .offset(y: drift ? -5 : 5)
        .accessibilityHidden(true)
        .onAppear {
            guard !Theme.reduceMotion else { return }
            withAnimation(.easeInOut(duration: 3.2).repeatForever(autoreverses: true)) { drift = true }
        }
    }
}

/// A jagged crack across the planet's face (in a unit square).
private struct Crack: Shape {
    func path(in rect: CGRect) -> Path {
        let points: [CGPoint] = [(0.30, 0.14), (0.46, 0.38), (0.38, 0.52), (0.60, 0.70), (0.54, 0.86)]
            .map { CGPoint(x: rect.minX + $0.0 * rect.width, y: rect.minY + $0.1 * rect.height) }
        var path = Path()
        path.addLines(points)
        // A small branch.
        path.move(to: CGPoint(x: rect.minX + 0.46 * rect.width, y: rect.minY + 0.38 * rect.height))
        path.addLine(to: CGPoint(x: rect.minX + 0.62 * rect.width, y: rect.minY + 0.34 * rect.height))
        return path
    }
}
