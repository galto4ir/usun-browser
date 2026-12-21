import Foundation
import UsunCore

/// The sidebar's width, which the user drags at its right edge: one width for every
/// window, kept in the settings table. Windows follow `width` while it changes.
final class SidebarWidthSetting: ObservableObject {
    static let shared = SidebarWidthSetting()

    @Published private(set) var width = CGFloat(SidebarWidth.standard)
    /// The sidebar's width while the Library is open (`SidebarWidth.library`).
    @Published private(set) var libraryWidth = CGFloat(SidebarWidth.libraryStandard)
    /// The width when the drag of the sidebar's edge began; nil while there is no drag.
    /// Hidden Profiles' sidebars keep it until the drag ends (see SessionSidebar).
    @Published private(set) var dragStartWidth: CGFloat?
    private var store: BrowserStore?

    /// Reads the saved width (once the store is open).
    func load(from store: BrowserStore) {
        self.store = store
        width = CGFloat(SidebarWidth.parse((try? store.setting(SettingKey.sidebarWidth)) ?? nil))
        libraryWidth = CGFloat(SidebarWidth.parseLibrary((try? store.setting(SettingKey.libraryWidth)) ?? nil))
    }

    /// While dragging: follows the pointer, not saved yet.
    func preview(_ width: CGFloat) {
        if dragStartWidth == nil { dragStartWidth = self.width }
        let clamped = CGFloat(SidebarWidth.clamp(Double(width)))
        if clamped != self.width { self.width = clamped }
    }

    /// The drag ended (or a reset): keeps the width.
    func save() {
        dragStartWidth = nil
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

    // The same for the Library's width (dragging the edge while the Library is open).

    func previewLibrary(_ width: CGFloat) {
        let clamped = CGFloat(SidebarWidth.clampLibrary(Double(width)))
        if clamped != libraryWidth { libraryWidth = clamped }
    }

    func saveLibrary() {
        do {
            try store?.setSetting(SettingKey.libraryWidth, to: String(Int(libraryWidth)))
        } catch {
            NSLog("Usun: could not save the Library width: %@", "\(error)")
        }
    }

    func resetLibrary() {
        previewLibrary(CGFloat(SidebarWidth.libraryStandard))
        saveLibrary()
    }
}
