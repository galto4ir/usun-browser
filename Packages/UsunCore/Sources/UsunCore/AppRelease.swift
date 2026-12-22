import Foundation

/// A version like 0.2.0 ("v0.2.0" and "0.2" too), compared number by number.
public struct AppVersion: Comparable, Sendable, CustomStringConvertible {
    let numbers: [Int]

    public init?(_ text: String) {
        let parts = (text.lowercased().hasPrefix("v") ? String(text.dropFirst()) : text)
            .split(separator: ".", omittingEmptySubsequences: false)
        let numbers = parts.compactMap { part in part.allSatisfy(\.isASCII) ? UInt16(part).map(Int.init) : nil }
        guard (1...4).contains(parts.count), numbers.count == parts.count else { return nil }
        self.numbers = numbers + Array(repeating: 0, count: 4 - numbers.count)
    }

    public var description: String {
        numbers.prefix(numbers[3] == 0 ? 3 : 4).map(String.init).joined(separator: ".")
    }

    public static func < (a: AppVersion, b: AppVersion) -> Bool { a.numbers.lexicographicallyPrecedes(b.numbers) }
}

/// A published release of Usun, read from GitHub's answer.
public struct AppRelease: Equatable, Sendable {
    /// The newest published release: drafts and pre-releases are never in it.
    public static let latestURL = URL(string: "https://api.github.com/repos/galto4ir/usun-browser/releases/latest")!
    static let pagePrefix = "https://github.com/galto4ir/usun-browser/releases/"

    public let version: AppVersion
    /// Its page on GitHub, with the download.
    public let page: URL

    /// Nil unless it is a release of Usun with a version number.
    public init?(json: Data) {
        struct Answer: Decodable {
            let tag_name: String
            let html_url: String
        }
        guard let answer = try? JSONDecoder().decode(Answer.self, from: json),
              let version = AppVersion(answer.tag_name),
              answer.html_url.hasPrefix(Self.pagePrefix), let page = URL(string: answer.html_url) else { return nil }
        self.version = version
        self.page = page
    }
}
