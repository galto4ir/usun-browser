import SwiftUI
import UsunCore

/// The sidebar's memory line, above the profile icons: how much memory the whole browser
/// uses and its share of the Mac's RAM ("1.4 GB · 9% of 16 GB"), over a thin bar of that
/// share. Hover for the details.
struct MemoryFooter: View {
    @ObservedObject var meter: MemoryMeter = .shared
    @Environment(\.themePalette) private var palette
    @State private var hovering = false
    @State private var pressed = false

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            if let usage = meter.usage {
                HStack(spacing: 6) {
                    Image(systemName: "memorychip")
                        .font(.system(size: 10, weight: .medium))
                    Text(usage.summary)
                        .font(Theme.ui(12, .medium))
                        .monospacedDigit()
                        .lineLimit(1)
                        .truncationMode(.tail)
                    Spacer(minLength: 4)
                    // Says it opens something: always there, brighter under the pointer.
                    HStack(spacing: 3) {
                        if hovering {
                            Text("Task Manager")
                                .font(Theme.ui(11, .medium))
                                .transition(.opacity.combined(with: .move(edge: .trailing)))
                        }
                        Image(systemName: "chevron.right")
                            .font(.system(size: 9, weight: .semibold))
                    }
                }
                .foregroundColor(hovering ? palette.primaryText.color : palette.tertiaryText.color)
                GeometryReader { proxy in
                    ZStack(alignment: .leading) {
                        Capsule().fill(palette.hairline.color)
                        Capsule()
                            .fill(palette.secondaryText.color)
                            .frame(width: max(2, proxy.size.width * usage.share))
                    }
                }
                .frame(height: 2)
                .animation(.easeOut(duration: 0.3), value: usage.share)
            }
        }
        // A button's shape: a rounded background under the pointer, darker while pressed.
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(pressed ? palette.selection.color : (hovering ? palette.hover.color : .clear))
        )
        .scaleEffect(pressed ? 0.98 : 1)
        .padding(.horizontal, 4)
        .padding(.top, 2)
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
        .animation(.easeOut(duration: 0.15), value: hovering)
        .animation(.easeOut(duration: 0.1), value: pressed)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(meter.usage.map { "Memory: Usun uses \($0.summary)" } ?? "Memory")
        .accessibilityHint("Opens the Task Manager")
        .accessibilityAddTraits(.isButton)
        // A click opens the Task Manager: which tabs use the memory, and End Process.
        .gesture(
            DragGesture(minimumDistance: 0)
                .onChanged { _ in pressed = true }
                .onEnded { value in
                    pressed = false
                    if abs(value.translation.width) < 6, abs(value.translation.height) < 6 {
                        TaskManagerWindowController.shared.show()
                    }
                }
        )
        .onHover { inside in
            hovering = inside
            if inside { NSCursor.pointingHand.push() } else { NSCursor.pop() }
        }
        .help("Open Task Manager (⇧Esc): which tabs use memory; end a frozen one")
        .onAppear { meter.start() }
        .onDisappear { meter.stop() }
    }
}
