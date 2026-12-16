import XCTest
@testable import UsunCore

final class TaskTableTests: XCTestCase {
    private let mb: UInt64 = 1_048_576

    func testCPUPercentFromTwoReadings() {
        let a = ProcessSample(memory: 0, cpuTime: 1_000_000_000)
        let b = ProcessSample(memory: 0, cpuTime: 1_500_000_000)
        XCTAssertEqual(TaskTable.cpuPercent(previous: a, now: b, elapsed: 1)!, 50, accuracy: 0.001)
        XCTAssertNil(TaskTable.cpuPercent(previous: nil, now: b, elapsed: 1))
        XCTAssertNil(TaskTable.cpuPercent(previous: b, now: a, elapsed: 1), "a new process with the same id")
    }

    func testTabsSharingAProcessAreOneRowAndRowsAreByMemory() {
        let tabs = [
            TaskTab(id: "a", title: "Mail", profileName: "Work", pid: 10),
            TaskTab(id: "b", title: "Mail 2", profileName: "Work", pid: 10),
            TaskTab(id: "c", title: "Video", profileName: "Home", pid: 11, isUnresponsive: true),
            TaskTab(id: "d", title: "Asleep", profileName: "Home", pid: 0),
        ]
        let now: [Int32: ProcessSample] = [
            1: ProcessSample(memory: 300 * mb, cpuTime: 0),
            10: ProcessSample(memory: 200 * mb, cpuTime: 0),
            11: ProcessSample(memory: 900 * mb, cpuTime: 0),
            20: ProcessSample(memory: 50 * mb, cpuTime: 0),
            21: ProcessSample(memory: 70 * mb, cpuTime: 0),
        ]
        let rows = TaskTable.rows(tabs: tabs, appPID: 1, processes: [1, 10, 11, 20, 21, 22],
                                  now: now, previous: [:], elapsed: 2)
        XCTAssertEqual(rows.map(\.id), ["pid-11", "browser", "pid-10", "helpers"])
        XCTAssertEqual(rows[2].tabs.map(\.id), ["a", "b"])
        XCTAssertTrue(rows[0].isUnresponsive)
        XCTAssertEqual(rows[3].memory, 120 * mb, "helpers summed; 22 has no reading (ended)")
        XCTAssertNil(rows[0].cpu, "no previous reading yet")
    }
}

final class MemoryBreakdownTests: XCTestCase {
    func testTheFourPartsAddUpToEverything() {
        let mb: UInt64 = 1_048_576
        let now: [Int32: ProcessSample] = [
            1: ProcessSample(memory: 136 * mb, cpuTime: 0),   // Usun
            2: ProcessSample(memory: 440 * mb, cpuTime: 0),   // graphics
            3: ProcessSample(memory: 52 * mb, cpuTime: 0),    // network
            10: ProcessSample(memory: 290 * mb, cpuTime: 0),  // Facebook
            11: ProcessSample(memory: 30 * mb, cpuTime: 0),   // an iframe's renderer
        ]
        let rows = TaskTable.rows(tabs: [TaskTab(id: "f", title: "Facebook", profileName: "", pid: 10)],
                                  appPID: 1, processes: [1, 2, 3, 10, 11], now: now, previous: [:], elapsed: 0)
        let parts = MemoryBreakdown(rows: rows, now: now, graphicsPIDs: [2])
        XCTAssertEqual(parts, MemoryBreakdown(tabs: 290 * mb, browser: 136 * mb, graphics: 440 * mb, other: 82 * mb))
        XCTAssertEqual(parts.total, 948 * mb)
    }
}
