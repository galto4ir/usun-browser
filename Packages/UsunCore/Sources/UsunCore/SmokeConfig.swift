import Foundation

/// End-to-end smoke test settings, read from the environment:
/// USUN_SMOKE_URL (page to load), USUN_SMOKE_TITLE (title that means success),
/// USUN_SMOKE_OUT (result JSON path), USUN_SMOKE_TIMEOUT (seconds, default 30).
public struct SmokeConfig: Sendable, Equatable {
    public struct Result: Codable, Equatable, Sendable {
        public let ok: Bool
        public let title: String
        public let url: String
        public let elapsedMs: Int

        public init(ok: Bool, title: String, url: String, elapsedMs: Int) {
            self.ok = ok
            self.title = title
            self.url = url
            self.elapsedMs = elapsedMs
        }
    }

    public let url: URL
    public let expectedTitle: String
    public let output: URL
    public let timeout: TimeInterval

    public init?(environment: [String: String]) {
        guard let rawURL = environment["USUN_SMOKE_URL"], let url = URL(string: rawURL),
              let title = environment["USUN_SMOKE_TITLE"], !title.isEmpty,
              let out = environment["USUN_SMOKE_OUT"], !out.isEmpty
        else { return nil }
        self.url = url
        self.expectedTitle = title
        self.output = URL(fileURLWithPath: out)
        self.timeout = environment["USUN_SMOKE_TIMEOUT"].flatMap(TimeInterval.init)
            .flatMap { $0.isFinite && $0 > 0 ? $0 : nil } ?? 30
    }

    public func write(_ result: Result) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        try encoder.encode(result).write(to: output, options: .atomic)
    }
}
