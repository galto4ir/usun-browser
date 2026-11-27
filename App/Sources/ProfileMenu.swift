import AppKit
import SwiftUI
import UsunCore

/// One window's Profile menu (right-click on the Profile label row, on the sidebar's
/// empty area or on a Profile icon; the label row's "…"): Change Profile Icon…, Rename
/// Profile…, Edit Theme Color…, New Folder, Edit Profile… and Delete Profile…. It keeps
/// which popover (icon picker, theme editor) is open and where, and whose name is being
/// edited in place on the label row.
final class ProfileMenuModel: ObservableObject {
    enum Kind { case icon, theme }
    /// Where a popover is anchored: the label row (the shown profile) or a Profile icon.
    enum Anchor { case labelRow, profileBar }

    struct Popover: Equatable {
        var kind: Kind
        var profileID: String
        var anchor: Anchor
    }

    @Published var popover: Popover?
    /// The profile whose name the label row is editing.
    @Published var renamingProfileID: String?

    let session: WindowSession
    /// The existing Edit Profile sheet and Delete Profile alert (AppDelegate).
    var onEdit: (String) -> Void = { _ in }
    var onDelete: (String) -> Void = { _ in }
    /// A change couldn't be saved (message, detail).
    var onError: (String, String) -> Void = { message, detail in NSLog("Usun: %@: %@", message, detail) }

    init(session: WindowSession) {
        self.session = session
    }

    var profiles: ProfileManager { session.profiles }

    func canDelete(_ id: String) -> Bool { profiles.profiles.count > 1 }

    /// Whether the popover of `kind` for `profileID` at `anchor` is open (for `.popover`).
    func isShowing(_ kind: Kind, _ profileID: String, at anchor: Anchor) -> Binding<Bool> {
        Binding(
            get: { [weak self] in self?.popover == Popover(kind: kind, profileID: profileID, anchor: anchor) },
            set: { [weak self] shown in
                guard let self else { return }
                if shown {
                    self.popover = Popover(kind: kind, profileID: profileID, anchor: anchor)
                } else if self.popover == Popover(kind: kind, profileID: profileID, anchor: anchor) {
                    self.popover = nil
                }
            }
        )
    }

    func showPopover(_ kind: Kind, for id: String, at anchor: Anchor) {
        // On the label row it is always the shown profile's.
        if anchor == .labelRow, id != session.current.profileRecord.id { return }
        popover = Popover(kind: kind, profileID: id, anchor: anchor)
    }

    /// Rename Profile…: the label row edits the name in place. Another profile is shown
    /// first (a cross-fade, as for its tabs chosen in the command bar).
    func startRename(_ id: String) {
        guard show(id) else { return }
        renamingProfileID = id
    }

    /// New Folder: at the top of the profile's Pinned, its title edited in place.
    func newFolder(_ id: String) {
        guard show(id) else { return }
        session.current.newFolder()
    }

    /// The label row's rename ended: a new name (empty keeps the old one), or nil (Esc).
    func finishRename(_ id: String, name: String?) {
        if renamingProfileID == id { renamingProfileID = nil }
        guard let name else { return }
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, var record = profiles.profile(id), record.name != trimmed else { return }
        record.name = trimmed
        save(record)
    }

    /// The icon picker's choice (`.letter`: the trash button) is saved at once.
    func setIcon(_ id: String, _ icon: ProfileIcon) {
        guard var record = profiles.profile(id), record.icon != icon.stored else { return }
        record.icon = icon.stored
        save(record)
    }

    /// Saves the theme of an open theme editor (its window is closing or the app is
    /// quitting, and the popover may not get to close first).
    func commitOpenThemeEditor() {
        guard let popover, popover.kind == .theme else { return }
        do {
            try profiles.commitPreview(popover.profileID)
        } catch {
            NSLog("Usun: could not save the theme: %@", "\(error)")
        }
    }

    private func save(_ record: ProfileRecord) {
        do {
            try profiles.update(record)
        } catch {
            onError("The profile could not be saved", "\(error)")
        }
    }

    /// Shows `id` if it isn't shown. False if it can't be.
    private func show(_ id: String) -> Bool {
        guard id != session.current.profileRecord.id else { return true }
        var switched = false
        withAnimation(Theme.crossFade) { switched = session.switchTo(id) }
        return switched && session.current.profileRecord.id == id
    }
}

/// The Profile menu's items for one profile, in Arc's order.
struct ProfileMenuItems: View {
    let model: ProfileMenuModel
    let profileID: String
    let anchor: ProfileMenuModel.Anchor

    var body: some View {
        Button("Change Profile Icon…") { model.showPopover(.icon, for: profileID, at: anchor) }
        Button("Rename Profile…") { model.startRename(profileID) }
        Button("Edit Theme Color…") { model.showPopover(.theme, for: profileID, at: anchor) }
        Divider()
        Button("New Folder") { model.newFolder(profileID) }
        Divider()
        Button("Edit Profile… (⌘,)") { model.onEdit(profileID) }
        Divider()
        Button("Delete Profile…") { model.onDelete(profileID) }
            .disabled(!model.canDelete(profileID))
    }
}

extension View {
    /// The icon picker and theme editor popovers of `profileID`, anchored on this view.
    func profilePopovers(_ model: ProfileMenuModel, profileID: String, at anchor: ProfileMenuModel.Anchor) -> some View {
        self
            .popover(isPresented: model.isShowing(.icon, profileID, at: anchor), arrowEdge: .bottom) {
                IconPickerPopover(model: model, profileID: profileID)
            }
            .popover(isPresented: model.isShowing(.theme, profileID, at: anchor), arrowEdge: .bottom) {
                ThemeEditorPopover(profiles: model.profiles, profileID: profileID) { error in
                    model.onError("The theme could not be saved", "\(error)")
                }
            }
    }
}
