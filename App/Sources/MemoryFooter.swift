import SwiftUI
import UsunCore

/// The sidebar's memory line, above the profile icons: how much memory the whole browser
/// uses and its share of the Mac's RAM ("1.4 GB · 9% of 16 GB"), over a thin bar of that
/// share. Hover for the details.
struct MemoryFooter: View {
    @ObservedObject var meter: MemoryMeter = .shared
    @Environment(\.themePalette) private var palette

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
                }
                .foregroundColor(palette.tertiaryText.color)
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
        .padding(.horizontal, 12)
        .padding(.top, 6)
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
        .help(helpText)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(meter.usage.map { "Memory: Usun uses \($0.summary)" } ?? "Memory")
        // A click opens the Task Manager: which tabs use the memory, and End Process.
        .contentShape(Rectangle())
        .onTapGesture { TaskManagerWindowController.shared.show() }
        .onHover { inside in
            if inside { NSCursor.pointingHand.push() } else { NSCursor.pop() }
        }
        .help("Task Manager (⇧Esc): which tabs use memory; end a frozen one")
        .onAppear { meter.start() }
        .onDisappear { meter.stop() }
    }

    private var helpText: String {
        guard let usage = meter.usage else { return "" }
        return "Usun Browser, with every page and helper process, uses \(MemoryUsage.format(usage.used)) "
            + "of this Mac's \(MemoryUsage.format(usage.total)) of memory (\(usage.percentText))."
    }
}
