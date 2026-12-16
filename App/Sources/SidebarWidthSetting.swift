import Foundation
import UsunCore

/// The sidebar's width, which the user drags at its right edge: one width for every
/// window, kept in the settings table. Windows follow `width` while it changes.
final class SidebarWidthSetting: ObservableObject {
    static let shared = SidebarWidthSetting()

    @Published private(set) var width = CGFloat(SidebarWidth.standard)
    private var store: BrowserStore?

    /// Reads the saved width (once the store is open).
    func load(from store: BrowserStore) {
        self.store = store
        width = CGFloat(SidebarWidth.parse((try? store.setting(SettingKey.sidebarWidth)) ?? nil))
    }

    /// While dragging: follows the pointer, not saved yet.
    func preview(_ width: CGFloat) {
        let clamped = CGFloat(SidebarWidth.clamp(Double(width)))
        if clamped != self.width { self.width = clamped }
    }

    /// The drag ended (or a reset): keeps the width.
    func save() {
        do {
            try store?.setSetting(SettingKey.sidebarWidth, to: SidebarWidth.format(Double(width)))
        } catch {
            NSLog("Usun: could not save the sidebar width: %@", "\(error)")
        }
    }

    func reset() {
        preview(CGFloat(SidebarWidth.standard))
        save()
    }
}
