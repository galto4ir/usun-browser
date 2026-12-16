import AppKit
import Darwin
import SwiftUI
import UsunCore

/// The Task Manager's data: every open (loaded) tab of every window, grouped by the
/// renderer process it runs in, with its memory and CPU, and Usun itself. Chromium's
/// helper processes (GPU, network…) are not listed; they count in the total at the bottom.
/// Reads every `interval` seconds off the main thread while the window is open. It runs in
/// the browser process, so it keeps working while a page is frozen.
@MainActor
final class TaskManagerModel: ObservableObject {
    static let interval: TimeInterval = 1.5

    /// A loaded tab and the name of its profile.
    struct LiveTab {
        let model: TabViewModel
        let profileName: String
    }

    @Published private(set) var rows: [TaskRow] = []
    @Published private(set) var total: MemoryUsage?

    /// Every loaded tab right now (set by the app).
    var liveTabs: () -> [LiveTab] = { [] }
    private(set) var models: [String: TabViewModel] = [:]

    private var timer: Timer?
    private var previous: [Int32: ProcessSample] = [:]
    private var previousTime: TimeInterval?
    private var reading = false
    private let queue = DispatchQueue(label: "usun.task-manager", qos: .utility)

    func start() {
        guard timer == nil else { return }
        sample()
        timer = Timer.scheduledTimer(withTimeInterval: Self.interval, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.sample() }
        }
        timer?.tolerance = 0.3
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        previous = [:]
        previousTime = nil
    }

    func model(_ id: String) -> TabViewModel? { models[id] }

    /// Ends the row's renderer (all its tabs).
    func endProcess(_ row: TaskRow) {
        guard row.kind == .tabs, let first = row.tabs.first else { return }
        models[first.id]?.forceQuit()
        // Read again soon, so the row goes away without waiting for the next tick.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in self?.sample() }
    }

    private func sample() {
        guard !reading else { return }
        let live = liveTabs()
        models = Dictionary(live.map { ($0.model.id, $0.model) }, uniquingKeysWith: { first, _ in first })
        let tabs = live.compactMap { entry -> TaskTab? in
            guard let pid = entry.model.rendererPID else { return nil }
            return TaskTab(id: entry.model.id, title: entry.model.displayTitle, profileName: entry.profileName,
                           pid: pid, isUnresponsive: entry.model.isUnresponsive)
        }
        reading = true
        let previous = self.previous
        let previousTime = self.previousTime
        queue.async { [weak self] in
            let app = getpid()
            let processes = MemoryUsage.processTree(root: app, children: Self.childProcesses)
            var now: [Int32: ProcessSample] = [:]
            for pid in processes {
                if let sample = Self.sample(of: pid) { now[pid] = sample }
            }
            let time = ProcessInfo.processInfo.systemUptime
            let elapsed = previousTime.map { time - $0 } ?? 0
            let rows = TaskTable.rows(tabs: tabs, appPID: app, processes: processes,
                                      now: now, previous: previous, elapsed: elapsed)
            let used = now.values.reduce(UInt64(0)) { $0 + $1.memory }
            let total = MemoryUsage(used: used, total: ProcessInfo.processInfo.physicalMemory)
            Task { @MainActor in
                guard let self else { return }
                self.reading = false
                guard self.timer != nil else { return }
                self.previous = now
                self.previousTime = time
                let tabRows = rows.filter { $0.kind != .helpers }
                if self.rows != tabRows { self.rows = tabRows }
                if self.total?.summary != total.summary { self.total = total }
            }
        }
    }

    /// Memory and CPU time so far (nanoseconds) of a process, nil if it has gone.
    nonisolated private static func sample(of pid: Int32) -> ProcessSample? {
        var info = rusage_info_v2()
        let result = withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) {
                proc_pid_rusage(pid, RUSAGE_INFO_V2, $0)
            }
        }
        guard result == 0 else { return nil }
        // CPU times are in Mach ticks.
        let ticks = info.ri_user_time + info.ri_system_time
        return ProcessSample(memory: info.ri_phys_footprint,
                             cpuTime: ticks * UInt64(timebase.numer) / UInt64(max(timebase.denom, 1)))
    }

    nonisolated private static let timebase: mach_timebase_info_data_t = {
        var info = mach_timebase_info_data_t()
        mach_timebase_info(&info)
        return info
    }()

    nonisolated private static func childProcesses(of pid: Int32) -> [Int32] {
        let count = proc_listchildpids(pid, nil, 0)
        guard count > 0 else { return [] }
        var pids = [Int32](repeating: 0, count: Int(count) + 8)
        let found = pids.withUnsafeMutableBytes {
            proc_listchildpids(pid, $0.baseAddress, Int32($0.count))
        }
        return Array(pids.prefix(Int(max(0, found)))).filter { $0 > 0 }
    }
}

/// The Task Manager window (Window ▸ Task Manager, ⇧Esc, or a click on the memory meter).
/// One for the app; it reads only while open.
@MainActor
final class TaskManagerWindowController: NSWindowController, NSWindowDelegate {
    static let shared = TaskManagerWindowController()
    let model = TaskManagerModel()

    private init() {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 560, height: 420),
            styleMask: [.titled, .closable, .resizable, .miniaturizable],
            backing: .buffered, defer: true
        )
        window.title = "Task Manager"
        window.minSize = NSSize(width: 440, height: 260)
        window.appearance = NSAppearance(named: .darkAqua)
        window.isReleasedWhenClosed = false
        window.setFrameAutosaveName("UsunTaskManager")
        super.init(window: window)
        window.delegate = self
        let hosting = NSHostingController(rootView: TaskManagerView(model: model))
        hosting.sizingOptions = []  // the window keeps its own size (not the view's minimum)
        window.contentViewController = hosting
        window.setContentSize(NSSize(width: 620, height: 420))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    func show() {
        if window?.isVisible != true { window?.center() }
        model.start()
        showWindow(nil)
        window?.makeKeyAndOrderFront(nil)
    }

    func windowWillClose(_ notification: Notification) {
        model.stop()
    }
}

/// The list: what each process is, its memory and CPU, and End Process.
struct TaskManagerView: View {
    @ObservedObject var model: TaskManagerModel
    @State private var selection: TaskRow.ID?

    private var selected: TaskRow? { model.rows.first { $0.id == selection } }

    var body: some View {
        VStack(spacing: 0) {
            Table(model.rows, selection: $selection) {
                TableColumn("Task") { row in TaskLabel(row: row, model: model) }
                    .width(min: 200, ideal: 360)
                TableColumn("Memory") { row in
                    Text(Self.bytes(row.memory)).monospacedDigit()
                }
                .width(min: 70, ideal: 90)
                TableColumn("CPU") { row in
                    Text(row.cpu.map { String(format: "%.1f%%", $0) } ?? "–").monospacedDigit()
                }
                .width(min: 50, ideal: 60)
                TableColumn("") { row in
                    if row.kind == .tabs {
                        Button("End") { model.endProcess(row) }
                            .controlSize(.small)
                            .help("End this process: its tabs stop and show Reload")
                    }
                }
                .width(52)
            }
            Divider()
            HStack {
                if let total = model.total {
                    Text("Usun uses \(total.summary)")
                        .foregroundColor(.secondary)
                        .monospacedDigit()
                }
                Spacer()
                Button("End Process") { if let selected { model.endProcess(selected) } }
                    .disabled(selected?.kind != .tabs)
                    .keyboardShortcut(.delete, modifiers: [])
            }
            .padding(10)
        }
        .frame(minWidth: 440, minHeight: 260)
    }

    static func bytes(_ value: UInt64) -> String {
        ByteCountFormatter.string(fromByteCount: Int64(value), countStyle: .memory)
    }
}

/// A row's name: the tabs' icons and titles (and profile), or the browser or its helpers.
private struct TaskLabel: View {
    let row: TaskRow
    let model: TaskManagerModel

    var body: some View {
        HStack(spacing: 8) {
            switch row.kind {
            case .browser:
                Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 16, height: 16)
                Text("Usun Browser")
            case .helpers:
                Image(systemName: "gearshape.2").frame(width: 16)
                Text("Helpers (GPU, network, storage…)")
            case .tabs:
                icon
                VStack(alignment: .leading, spacing: 1) {
                    Text(title).lineLimit(1).truncationMode(.tail)
                    if row.tabs.count > 1 || !profile.isEmpty {
                        Text(detail).font(.caption).foregroundColor(.secondary).lineLimit(1)
                    }
                }
                if row.isUnresponsive {
                    Text("Not responding")
                        .font(.caption.weight(.semibold))
                        .foregroundColor(.white)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 1)
                        .background(Capsule().fill(Color.red.opacity(0.85)))
                }
            }
        }
    }

    private var title: String { row.tabs.first?.title ?? "" }
    private var profile: String { row.tabs.first?.profileName ?? "" }

    private var detail: String {
        let others = row.tabs.count - 1
        let more = others > 0 ? "and \(others) more tab\(others == 1 ? "" : "s")" : ""
        return [profile, more].filter { !$0.isEmpty }.joined(separator: " · ")
    }

    @ViewBuilder private var icon: some View {
        if let id = row.tabs.first?.id, let image = model.model(id)?.favicon {
            Image(nsImage: image).resizable().interpolation(.high).frame(width: 16, height: 16)
        } else {
            Image(systemName: "globe").frame(width: 16)
        }
    }
}
