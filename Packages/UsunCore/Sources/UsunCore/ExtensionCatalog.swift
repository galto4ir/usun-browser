import Foundation

/// An extension installed in a profile.
public struct InstalledExtension: Equatable, Sendable, Identifiable {
    public let id: String
    public let name: String
    public let version: String
    public let summary: String
    public let isEnabled: Bool
    public let icon: URL?
    /// Addresses in the extension; nil if it has none.
    public let popupURL: String?
    public let optionsURL: String?
    public let isFromStore: Bool

    public static let storeURL = "https://chromewebstore.google.com/"

    /// The id in a chrome-extension:// address.
    public static func id(of url: String) -> String? {
        guard let parts = URLComponents(string: url), parts.scheme == "chrome-extension" else { return nil }
        return parts.host
    }
}

/// Reads Chromium's `extensions.settings` preference and the extensions' own files.
public enum ExtensionCatalog {
    /// `settings` is the preference as JSON; `profile` the profile's folder. Chromium's own
    /// parts, themes and extensions whose files are gone are left out. Sorted by name.
    public static func extensions(settings: Data, profile: URL, language: String = "en") -> [InstalledExtension] {
        guard let all = (try? JSONSerialization.jsonObject(with: settings)) as? [String: Any] else { return [] }
        return all.compactMap { id, value in
            guard let entry = value as? [String: Any], isID(id) else { return nil }
            // 5 and 10: component extensions (Manifest::Location); 3: installed by policy is fine.
            if let location = entry["location"] as? Int, location == 5 || location == 10 { return nil }
            guard let path = entry["path"] as? String else { return nil }
            let folder = path.hasPrefix("/") ? URL(fileURLWithPath: path)
                : profile.appendingPathComponent("Extensions").appendingPathComponent(path)
            guard let manifest = json(folder.appendingPathComponent("manifest.json")), manifest["theme"] == nil,
                  let rawName = manifest["name"] as? String else { return nil }
            let messages = messages(folder, manifest: manifest, language: language)
            func text(_ value: Any?) -> String { localized(value as? String ?? "", messages) }
            func page(_ value: Any?) -> String? {
                guard let page = value as? String, !page.isEmpty else { return nil }
                return "chrome-extension://\(id)/" + (page.hasPrefix("/") ? String(page.dropFirst()) : page)
            }
            let action = (manifest["action"] ?? manifest["browser_action"] ?? manifest["page_action"]) as? [String: Any]
            let name = text(rawName)
            return InstalledExtension(
                id: id, name: name.isEmpty ? id : name, version: manifest["version"] as? String ?? "",
                summary: text(manifest["description"]), isEnabled: isEnabled(entry),
                icon: icon(manifest["icons"], in: folder) ?? icon(action?["default_icon"], in: folder),
                popupURL: page(action?["default_popup"]),
                optionsURL: page((manifest["options_ui"] as? [String: Any])?["page"] ?? manifest["options_page"]),
                isFromStore: entry["from_webstore"] as? Bool ?? false)
        }
        .sorted { ($0.name.lowercased(), $0.id) < ($1.name.lowercased(), $1.id) }
    }

    static func isID(_ id: String) -> Bool { id.count == 32 && id.allSatisfy { ("a"..."p").contains($0) } }

    private static func isEnabled(_ entry: [String: Any]) -> Bool {
        if let reasons = entry["disable_reasons"] as? [Any] { return reasons.isEmpty }
        return (entry["disable_reasons"] as? Int ?? 0) == 0
    }

    private static func json(_ url: URL) -> [String: Any]? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return (try? JSONSerialization.jsonObject(with: data, options: [.json5Allowed])) as? [String: Any]
    }

    /// The icon nearest above 48 pixels, else the largest; only a file inside the extension.
    private static func icon(_ value: Any?, in folder: URL) -> URL? {
        let path: String?
        if let sizes = value as? [String: String] {
            let sorted = sizes.compactMap { size, path in Int(size).map { ($0, path) } }.sorted { $0.0 < $1.0 }
            path = (sorted.first { $0.0 >= 48 } ?? sorted.last)?.1
        } else {
            path = value as? String
        }
        guard let path else { return nil }
        let file = folder.appendingPathComponent(path).standardizedFileURL
        guard file.path.hasPrefix(folder.standardizedFileURL.path + "/"), FileManager.default.fileExists(atPath: file.path) else { return nil }
        return file
    }

    private static func messages(_ folder: URL, manifest: [String: Any], language: String) -> [String: String] {
        guard let fallback = manifest["default_locale"] as? String else { return [:] }
        var result: [String: String] = [:]
        for locale in [fallback, language] where locale.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "_" }) {
            for (key, value) in json(folder.appendingPathComponent("_locales/\(locale)/messages.json")) ?? [:] {
                if let message = (value as? [String: Any])?["message"] as? String { result[key.lowercased()] = message }
            }
        }
        return result
    }

    private static func localized(_ text: String, _ messages: [String: String]) -> String {
        guard text.hasPrefix("__MSG_"), text.hasSuffix("__"), text.count > 8 else { return text }
        return messages[text.dropFirst(6).dropLast(2).lowercased()] ?? ""
    }
}
