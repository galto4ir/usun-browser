import Foundation
import UsunCore

/// The welcome and import card's state: which step it shows, what is chosen, and how far
/// the import is. Main thread.
final class ImportFlowModel: ObservableObject {
    enum Mode { case firstLaunch, menu }
    enum Step: Equatable { case welcome, choose, customize, importing, done, yours, hello }

    /// How long the finished rows (✓ and counts) stay before All set. None in a smoke run.
    static var doneDelay: TimeInterval { SmokeRunner.isConfigured ? 0 : 1.2 }

    let mode: Mode
    let choices: [ImportChoice]
    let tiles: [ImportTile]

    @Published private(set) var step: Step
    /// The last step change went back (Customize › Back): steps slide in from the leading edge.
    @Published private(set) var movingBack = false
    /// On the way to the closing hello: the step leaving fades instead of sliding.
    @Published private(set) var sayingHello = false
    @Published var selection: ImportSelection
    @Published var options = ImportOptions()
    /// Chosen browsers that were running when Import was clicked: they must be quit first.
    @Published private(set) var running: [String] = []
    /// The items being imported, in order, and where each one is.
    @Published private(set) var importing: [ImportChoice] = []
    @Published private(set) var stages: [String: ImportStage] = [:]
    /// Each finished item's summary entry, by item id (sent with its final event).
    @Published private(set) var results: [String: ImportSummary.Profile] = [:]
    @Published private(set) var summary: ImportSummary?
    @Published private(set) var isStopping = false

    /// Called once, when the card should close; with the first imported Profile's id, if any.
    var onFinish: ((_ firstProfileID: String?) -> Void)?
    /// Make it yours (a fresh start): the first Profile as it is being chosen; nil skips
    /// the step. Set by the app at first launch.
    @Published var yours: ProfileRecord?
    /// Make it yours' Continue: saves the chosen Profile.
    var onPersonalize: ((ProfileRecord) -> Void)?

    private let controller: ImportController
    /// Bumped on every step change; a deferred change applies only if none came after it.
    private var stepGeneration = 0

    init(controller: ImportController, mode: Mode) {
        self.controller = controller
        self.mode = mode
        choices = controller.choices()
        tiles = ImportFlow.tiles(from: choices.map(\.summary))
        selection = ImportSelection(tiles: tiles)
        step = mode == .firstLaunch ? .welcome : .choose
    }

    /// An import was started and has not finished (also the one turn before its step shows).
    var isImportRunning: Bool { !importing.isEmpty && summary == nil }

    /// Nothing to import was found.
    var foundNothing: Bool { tiles.isEmpty }

    /// Tabs come from Arc Spaces only.
    var offersTabs: Bool { choices.contains { $0.arcSpace != nil } }

    var canStart: Bool {
        let tabs = options.tabs && selection.orderedChosen.contains { choice($0)?.arcSpace != nil }
        return selection.count > 0 && (tabs || options.bookmarks || options.history || options.cookies || options.passwords)
    }

    var importTitle: String { running.isEmpty ? ImportFlow.importButtonTitle(count: selection.count) : "Retry" }

    func choice(_ id: String) -> ImportChoice? { choices.first { $0.id == id } }

    // MARK: Steps

    /// Welcome's button: on to the choices, or straight into the browser when nothing was found.
    func getStarted() {
        guard step == .welcome else { return }
        foundNothing ? startFresh() : go(to: .choose)
    }

    /// Start fresh (or Start browsing with nothing to import): at first launch, first make
    /// the first Profile yours; otherwise (File › Import's Cancel) close.
    func startFresh() {
        guard mode == .firstLaunch, yours != nil, step == .welcome || step == .choose else { return finish() }
        go(to: .yours)
    }

    /// Make it yours' Continue: the chosen colour, icon and name, then the hello.
    func keepYours() {
        guard step == .yours else { return }
        if var chosen = yours {
            let name = chosen.name.trimmingCharacters(in: .whitespacesAndNewlines)
            chosen.name = name.isEmpty ? "Personal" : name
            onPersonalize?(chosen)
        }
        finish()
    }

    func customize() { if step == .choose { go(to: .customize) } }
    func back() { if step == .customize { go(to: .choose, back: true) } }

    /// Changes the step. When the direction changes, the step changes one turn later, so the
    /// view leaving already has the new direction's transition.
    private func go(to next: Step, back: Bool = false) {
        stepGeneration += 1
        guard movingBack != back else {
            step = next
            return
        }
        movingBack = back
        let generation = stepGeneration
        DispatchQueue.main.async { [weak self] in
            guard let self, self.stepGeneration == generation else { return }
            self.step = next
        }
    }

    /// The first launch's goodbye: the step fades out and "Hello, World" comes in.
    func sayHello() {
        guard !sayingHello else { return }
        stepGeneration += 1
        sayingHello = true
        let generation = stepGeneration
        DispatchQueue.main.async { [weak self] in
            guard let self, self.stepGeneration == generation else { return }
            self.step = .hello
        }
    }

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
        guard step == .choose || step == .customize, importing.isEmpty, canStart else { return }
        let chosen = selection.orderedChosen.compactMap(choice)
        running = controller.runningBrowsers(for: chosen)
        guard running.isEmpty else { return }
        importing = chosen
        stages = Dictionary(uniqueKeysWithValues: chosen.map { ($0.id, ImportStage.waiting) })
        go(to: .importing)
        controller.run(
            chosen, options: options,
            progress: { [weak self] event in
                guard let self else { return }
                self.stages[event.choiceID] = event.stage
                if let result = event.result { self.results[event.choiceID] = result }
            },
            completion: { [weak self] summary in
                guard let self else { return }
                self.summary = summary
                // The finished rows stay a moment before All set.
                DispatchQueue.main.asyncAfter(deadline: .now() + Self.doneDelay) { [weak self] in
                    guard let self, self.step == .importing else { return }
                    self.stepGeneration += 1
                    self.step = .done
                }
            }
        )
    }

    /// Stop: the import ends after its current step; what came over stays. Nothing once it
    /// has finished.
    func stop() {
        guard isImportRunning, !isStopping else { return }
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

    /// The summary entry of a finished item.
    func result(for id: String) -> ImportSummary.Profile? { results[id] }

    /// The Profile an item became, if it was created and still exists.
    func createdProfile(for id: String) -> ProfileRecord? {
        guard let profileID = result(for: id)?.profileID, !profileID.isEmpty else { return nil }
        return controller.profile(profileID)
    }

    /// The import was stopped before this item came over (and nothing went wrong with it).
    func wasStopped(_ id: String) -> Bool {
        guard summary?.stopped == true, stages[id] != .done else { return false }
        return result(for: id)?.problems.isEmpty ?? true
    }

    /// The item failed for a reason (its row is red).
    func isFailure(_ id: String) -> Bool { stages[id] == .failed && !wasStopped(id) }

    /// A row's status line: its counts when done, else what it is doing.
    func status(for id: String) -> String {
        let stage = stages[id] ?? .waiting
        if stage == .done, let result = result(for: id) { return ImportFlow.countsLine(result) }
        if wasStopped(id) { return "Not imported (stopped)" }
        return stage.status
    }
}
