import Darwin
import Foundation
import UsunCore

/// The whole browser's memory, as Activity Monitor's "Memory" column counts it (each
/// process's physical footprint): the app and every process under it (CEF's renderer,
/// GPU, network and other helpers), out of the Mac's RAM. One meter for the app; it reads
/// every `interval` seconds off the main thread while anything shows it, and publishes only
/// when the shown text changes.
@MainActor
final class MemoryMeter: ObservableObject {
    static let shared = MemoryMeter()
    static let interval: TimeInterval = 2

    @Published private(set) var usage: MemoryUsage?

    private var timer: Timer?
    private var viewers = 0
    private let queue = DispatchQueue(label: "usun.memory-meter", qos: .utility)

    /// A view showing the meter appeared: reading starts with the first one.
    func start() {
        viewers += 1
        guard timer == nil else { return }
        sample()
        timer = Timer.scheduledTimer(withTimeInterval: Self.interval, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.sample() }
        }
        timer?.tolerance = 0.5
    }

    /// It disappeared: reading stops with the last one.
    func stop() {
        viewers = max(0, viewers - 1)
        guard viewers == 0 else { return }
        timer?.invalidate()
        timer = nil
    }

    private func sample() {
        queue.async { [weak self] in
            let reading = Self.read()
            Task { @MainActor in
                guard let self, self.timer != nil else { return }
                if self.usage?.summary != reading.summary || self.usage == nil {
                    self.usage = reading
                }
            }
        }
    }

    /// How many processes the browser runs (itself and every helper).
    nonisolated static func processCount() -> Int {
        MemoryUsage.processTree(root: getpid(), children: childProcesses).count
    }

    nonisolated static func read() -> MemoryUsage {
        let pids = MemoryUsage.processTree(root: getpid(), children: childProcesses)
        let used = pids.reduce(UInt64(0)) { $0 + (footprint(of: $1) ?? 0) }
        return MemoryUsage(used: used, total: ProcessInfo.processInfo.physicalMemory)
    }

    /// A process's physical footprint in bytes (nil if it has gone or can't be read).
    nonisolated static func footprint(of pid: Int32) -> UInt64? {
        var info = rusage_info_v2()
        let result = withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) {
                proc_pid_rusage(pid, RUSAGE_INFO_V2, $0)
            }
        }
        return result == 0 ? info.ri_phys_footprint : nil
    }

    nonisolated private static func childProcesses(of pid: Int32) -> [Int32] {
        let count = proc_listchildpids(pid, nil, 0)
        guard count > 0 else { return [] }
        // Room for a few more, in case helpers start between the two calls.
        var pids = [Int32](repeating: 0, count: Int(count) + 8)
        let found = pids.withUnsafeMutableBytes {
            proc_listchildpids(pid, $0.baseAddress, Int32($0.count))
        }
        return Array(pids.prefix(Int(max(0, found)))).filter { $0 > 0 }
    }
}
