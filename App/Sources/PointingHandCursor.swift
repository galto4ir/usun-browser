import AppKit
import SwiftUI

extension View {
    /// The pointing-hand cursor while the pointer is over this view, as on a link.
    func pointingHandCursor() -> some View { modifier(PointingHandCursor()) }
}

/// Pushes the cursor on entry and pops it on exit, and also when the view goes away while
/// under the pointer (a Profile removed, the sidebar hidden), so the cursor never sticks.
private struct PointingHandCursor: ViewModifier {
    @State private var pushed = false

    func body(content: Content) -> some View {
        content
            .onHover { inside in
                if inside, !pushed {
                    NSCursor.pointingHand.push()
                    pushed = true
                } else if !inside, pushed {
                    NSCursor.pop()
                    pushed = false
                }
            }
            .onDisappear {
                if pushed {
                    NSCursor.pop()
                    pushed = false
                }
            }
    }
}
