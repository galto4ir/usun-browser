import Foundation

/// One reading of a process: its memory (physical footprint, as Activity Monitor's
/// "Memory" column) and the CPU time it has used so far, in nanoseconds.
public struct ProcessSample: Equatable, Sendable {
    public var memory: UInt64
    public var cpuTime: UInt64

    public init(memory: UInt64, cpuTime: UInt64) {
        self.memory = memory
        self.cpuTime = cpuTime
    }
}

/// A loaded tab as the Task Manager sees it.
public struct TaskTab: Equatable, Sendable, Identifiable {
    public var id: String
    public var title: String
    public var profileName: String
    /// The renderer process it runs in (0: none yet, or it ended).
    public var pid: Int32
    public var isUnresponsive: Bool

    public init(id: String, title: String, profileName: String, pid: Int32, isUnresponsive: Bool = false) {
        self.id = id
        self.title = title
        self.profileName = profileName
        self.pid = pid
        self.isUnresponsive = isUnresponsive
    }
}

/// A row of the Task Manager: one renderer process with the tabs in it, the browser
/// itself, or its other helpers (GPU, network, storage…) together.
public struct TaskRow: Equatable, Sendable, Identifiable {
    public enum Kind: Equatable, Sendable { case tabs, browser, helpers }

    public var id: String
    public var kind: Kind
    /// The tabs in this process (`.tabs` only), in the order given.
    public var tabs: [TaskTab]
    /// The process (nil for `.helpers`, several processes).
    public var pid: Int32?
    public var memory: UInt64
    /// CPU use since the previous reading, in percent of one core (nil on the first one).
    public var cpu: Double?

    /// Some tab in it is not responding.
    public var isUnresponsive: Bool { tabs.contains { $0.isUnresponsive } }
}

public enum TaskTable {
    /// CPU use between two readings of a process `elapsed` seconds apart, in percent of
    /// one core; nil without a previous reading, or if it went backwards (a new process
    /// with the same id).
    public static func cpuPercent(previous: ProcessSample?, now: ProcessSample, elapsed: TimeInterval) -> Double? {
        guard let previous, elapsed > 0, now.cpuTime >= previous.cpuTime else { return nil }
        return Double(now.cpuTime - previous.cpuTime) / (elapsed * 1e9) * 100
    }

    /// The rows, most memory first: a row per renderer process that has tabs, the browser
    /// (`appPID`) and the rest of `processes` as helpers. Tabs without a renderer, and
    /// processes without a reading (they ended), are left out.
    public static func rows(
        tabs: [TaskTab], appPID: Int32, processes: [Int32],
        now: [Int32: ProcessSample], previous: [Int32: ProcessSample], elapsed: TimeInterval
    ) -> [TaskRow] {
        func cpu(_ pid: Int32) -> Double? {
            now[pid].flatMap { cpuPercent(previous: previous[pid], now: $0, elapsed: elapsed) }
        }
        var rows: [TaskRow] = []
        var byPID: [Int32: [TaskTab]] = [:]
        var order: [Int32] = []
        for tab in tabs where tab.pid > 0 && now[tab.pid] != nil {
            if byPID[tab.pid] == nil { order.append(tab.pid) }
            byPID[tab.pid, default: []].append(tab)
        }
        for pid in order {
            rows.append(TaskRow(id: "pid-\(pid)", kind: .tabs, tabs: byPID[pid] ?? [], pid: pid,
                                memory: now[pid]?.memory ?? 0, cpu: cpu(pid)))
        }
        if let app = now[appPID] {
            rows.append(TaskRow(id: "browser", kind: .browser, tabs: [], pid: appPID, memory: app.memory, cpu: cpu(appPID)))
        }
        let helpers = Set(processes).subtracting(byPID.keys).subtracting([appPID]).filter { now[$0] != nil }
        if !helpers.isEmpty {
            let memory = helpers.reduce(UInt64(0)) { $0 + (now[$1]?.memory ?? 0) }
            let cpus = helpers.compactMap(cpu)
            rows.append(TaskRow(id: "helpers", kind: .helpers, tabs: [], pid: nil, memory: memory,
                                cpu: cpus.count == helpers.count ? cpus.reduce(0, +) : nil))
        }
        return rows.sorted { $0.memory != $1.memory ? $0.memory > $1.memory : $0.id < $1.id }
    }
}

/// Where the browser's memory goes, for the Task Manager's bar: the tabs' renderers, Usun
/// itself, Chromium's graphics process, and the rest (network, storage, pages' parts from
/// other sites…). The four add up to `total`.
public struct MemoryBreakdown: Equatable, Sendable {
    public var tabs: UInt64
    public var browser: UInt64
    public var graphics: UInt64
    public var other: UInt64

    public var total: UInt64 { tabs + browser + graphics + other }

    public init(tabs: UInt64, browser: UInt64, graphics: UInt64, other: UInt64) {
        self.tabs = tabs
        self.browser = browser
        self.graphics = graphics
        self.other = other
    }

    /// From all the rows (helpers included), the readings, and the graphics processes.
    public init(rows: [TaskRow], now: [Int32: ProcessSample], graphicsPIDs: Set<Int32>) {
        let total = now.values.reduce(UInt64(0)) { $0 + $1.memory }
        let tabs = rows.filter { $0.kind == .tabs }.reduce(UInt64(0)) { $0 + $1.memory }
        let browser = rows.first { $0.kind == .browser }?.memory ?? 0
        let graphics = graphicsPIDs.reduce(UInt64(0)) { $0 + (now[$1]?.memory ?? 0) }
        self.init(tabs: tabs, browser: browser, graphics: graphics,
                  other: total - min(total, tabs + browser + graphics))
    }
}
