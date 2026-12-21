import Combine
import Foundation
import UsunCore

/// App menu › Automatic Picture in Picture: whether a video playing in a tab the user
/// leaves goes to the picture-in-picture window (AutoPictureInPicture). On by default.
final class PictureInPictureSettings: ObservableObject {
    static let shared = PictureInPictureSettings()

    @Published private(set) var isEnabled = true
    private var store: BrowserStore?

    func load(from store: BrowserStore) {
        self.store = store
        isEnabled = AutoPictureInPicture.isEnabled((try? store.setting(SettingKey.autoPictureInPicture)) ?? nil)
    }

    func setEnabled(_ enabled: Bool) {
        isEnabled = enabled
        do {
            try store?.setSetting(SettingKey.autoPictureInPicture, to: enabled ? "true" : "false")
        } catch {
            NSLog("Usun: could not save the picture-in-picture setting: %@", "\(error)")
        }
    }
}
