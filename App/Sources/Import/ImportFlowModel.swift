import Foundation
import UsunCore

/// The welcome and import card's state: which step it shows, what is chosen, and how far
/// the import is. Main thread.
final class ImportFlowModel: ObservableObject {
    enum Mode { case firstLaunch, menu }
    enum Step: Equatable { case welcome, choose, customize, importing, done }

    let mode: Mode
    let choices: [ImportChoice]
    let tiles: [ImportTile]

    @Published private(set) var step: Step
    @Published var selection: ImportSelection
    @Published var options = ImportOptions()
    /// Chosen browsers that were running when Import was clicked: they must be quit first.
    @Published private(set) var running: [String] = []
    /// The items being imported, in order, and where each one is.
    @Published private(set) var importing: [ImportChoice] = []
    @Published private(set) var stages: [String: ImportStage] = [:]
    @Published private(set) var summary: ImportSummary?
    @Published private(set) var isStopping = false

    /// Called once, when the card should close; with the first imported Profile's id, if any.
    var onFinish: ((_ firstProfileID: String?) -> Void)?

    private let controller: ImportController

    init(controller: ImportController, mode: Mode) {
        self.controller = controller
        self.mode = mode
        choices = controller.choices()
        tiles = ImportFlow.tiles(from: choices.map(\.summary))
        selection = ImportSelection(tiles: tiles)
        step = mode == .firstLaunch ? .welcome : .choose
    }

    /// Nothing to import was found.
    var foundNothing: Bool { tiles.isEmpty }

    /// Tabs come from Arc Spaces only.
    var offersTabs: Bool { choices.contains { $0.arcSpace != nil } }

    var canStart: Bool {
        selection.count > 0
            && ((offersTabs && options.tabs) || options.bookmarks || options.history || options.cookies)
    }

    var importTitle: String { running.isEmpty ? ImportFlow.importButtonTitle(count: selection.count) : "Retry" }

    func choice(_ id: String) -> ImportChoice? { choices.first { $0.id == id } }

    // MARK: Steps

    /// Welcome's button: on to the choices, or straight into the browser when nothing was found.
    func getStarted() {
        foundNothing ? finish() : (step = .choose)
    }

    func customize() { if step == .choose { step = .customize } }
    func back() { if step == .customize { step = .choose } }

    func toggle(tile: ImportTile) {
        selection.toggle(tile: tile)
        running = []
    }

    func set(item id: String, on: Bool) {
        selection.set(item: id, on: on)
        running = []
    }

    /// Import (and Retry): starts unless a chosen browser is running.
    func start() {
        guard step == .choose || step == .customize, canStart else { return }
        let chosen = selection.orderedChosen.compactMap(choice)
        running = controller.runningBrowsers(for: chosen)
        guard running.isEmpty else { return }
        importing = chosen
        stages = Dictionary(uniqueKeysWithValues: chosen.map { ($0.id, ImportStage.waiting) })
        step = .importing
        controller.run(
            chosen, options: options,
            progress: { [weak self] event in self?.stages[event.choiceID] = event.stage },
            completion: { [weak self] summary in
                guard let self else { return }
                self.summary = summary
                self.step = .done
            }
        )
    }

    /// Stop: the import ends after its current step; what came over stays.
    func stop() {
        guard step == .importing, !isStopping else { return }
        isStopping = true
        controller.stop()
    }

    /// Closes the card (Start browsing, Start fresh, Cancel, Close).
    func finish() {
        let first = summary?.profiles.first { !$0.profileID.isEmpty }?.profileID
        let done = onFinish
        onFinish = nil
        done?(first)
    }

    // MARK: Rows

    /// The summary entry of an imported item (index-aligned with `importing`).
    func result(for id: String) -> ImportSummary.Profile? {
        guard let summary, let index = importing.firstIndex(where: { $0.id == id }),
              index < summary.profiles.count else { return nil }
        return summary.profiles[index]
    }

    /// A row's status line: its counts when done, else what it is doing.
    func status(for id: String) -> String {
        let stage = stages[id] ?? .waiting
        if stage == .done, let result = result(for: id) { return ImportFlow.countsLine(result) }
        if stage == .waiting, summary?.stopped == true { return "Not imported (stopped)" }
        return stage.status
    }
}
