import AppKit
import Combine
import UsunCore

/// Waits for the smoke page to set its success title, writes the result, then quits.
final class SmokeRunner {
    private let config: SmokeConfig
    private let tab: TabViewModel
    private let started = Date()
    private var cancellable: AnyCancellable?
    private var finished = false

    init(config: SmokeConfig, tab: TabViewModel) {
        self.config = config
        self.tab = tab
    }

    func start() {
        // @Published emits the new value before the property changes, so use the emitted value.
        cancellable = tab.$title.sink { [weak self] title in
            guard let self, title == self.config.expectedTitle else { return }
            self.finish(ok: true, title: title)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + config.timeout) { [weak self] in
            guard let self else { return }
            self.finish(ok: false, title: self.tab.title)
        }
    }

    private func finish(ok: Bool, title: String) {
        guard !finished else { return }
        finished = true
        let result = SmokeConfig.Result(
            ok: ok,
            title: title,
            url: tab.url,
            elapsedMs: Int(Date().timeIntervalSince(started) * 1000)
        )
        do {
            try config.write(result)
        } catch {
            NSLog("Usun smoke: could not write result: \(error)")
        }
        // Not from inside the publisher callback: quit on the next run-loop turn.
        DispatchQueue.main.async {
            NSApp.terminate(nil)
        }
    }
}
