import AppKit
import SwiftUI
import UsunCore

/// The window's backdrop, as in Arc: the desktop blurred behind the window (vibrancy),
/// the shown profile's theme colour over it, slightly see-through, and its grain. During
/// a profile slide the colour blends toward the profile coming in (SlideTint).
struct ThemeBackground: View {
    @ObservedObject var slide: ProfileSlide

    var body: some View {
        ZStack {
            Vibrancy()
            SlideTint(slide: slide) { ThemeFill(palette: $0) }
        }
        .ignoresSafeArea()
    }
}

/// A palette's background colour (at its `backgroundOpacity`, or fully opaque) with its
/// grain. It takes no clicks.
struct ThemeFill: View {
    let palette: ThemePalette
    /// Fully opaque: where nothing may show through (the sidebar over the page).
    var opaque = false

    var body: some View {
        ZStack {
            Rectangle().fill(palette.background.color.opacity(opaque ? 1 : palette.backgroundOpacity))
            GrainOverlay(opacity: palette.grainOpacity)
        }
        .allowsHitTesting(false)
    }
}

/// An NSVisualEffectView blending with what is behind the window (the sidebar material),
/// active while the window is.
struct Vibrancy: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = .sidebar
        view.blendingMode = .behindWindow
        view.state = .followsWindowActiveState
        return view
    }

    func updateNSView(_ view: NSVisualEffectView, context: Context) {}
}

/// A layer drawn with the shown profile's palette, blended toward a neighbour's palette as
/// far as it has slid in (`ProfileSlide.palette`). With Reduce Motion, a switch
/// cross-fades the old layer into the new one.
struct SlideTint<Layer: View>: View {
    @ObservedObject var slide: ProfileSlide
    @ViewBuilder let layer: (ThemePalette) -> Layer

    var body: some View {
        // A new id on a switch: with Reduce Motion the switch is animated, and the old
        // layer cross-fades into the new one. A slide's own switch is not animated, and
        // by then the blend is already the new profile's palette.
        layer(slide.blendedPalette)
            .id(slide.currentID)
            .transition(.opacity)
    }
}

