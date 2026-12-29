import Foundation

func scheduleTests() throws {
    guard let coverage = Frequency.twiceDaily.coverage,
          coverage.hours == 12, coverage.day == 2, coverage.week == 14,
          Frequency.continuous.coverage == nil else { throw Stop("Invalid queue suggestion") }
    print("Passed day and week counts and continuous shuffle fallback.")
    let now = Date(timeIntervalSinceReferenceDate: 800_000_000)
    func backup(_ age: TimeInterval, lastSet: TimeInterval? = nil) -> TimeInterval {
        CheckSchedule.delay(mode: .twiceDaily, changed: now.addingTimeInterval(-age),
                            lastSet: lastSet.map { now.addingTimeInterval(-$0) }, now: now)
    }
    guard backup(0) == 43210,
          backup(4 * 86400, lastSet: 1800) == 41410,
          backup(7200, lastSet: 86400) == 36010,
          backup(43200 + 3600) == 39610,
          backup(-100) == 43210,
          backup(43195) == 15,
          CheckSchedule.delay(mode: .continuous, changed: now, lastSet: nil, now: now) == 900,
          [1,2,3,4,5].map(CheckSchedule.retry) == [15,120,900,3600,3600]
    else { throw Stop("Invalid check schedule") }
    print("Passed 12-hour timing, stale dates, continuous mode and retry intervals.")
}

@MainActor
func monitorTests() async throws {
    let fm = FileManager.default
    let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? fm.removeItem(at: root) }
    let paths = Locations(library: root)
    for path in [paths.db, paths.settings] {
        try fm.createDirectory(at: path.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data([1]).write(to: path)
    }
    let wal = URL(fileURLWithPath: paths.db.path + "-wal")
    var changes = 0
    let monitor = ShuffleMonitor(paths: paths, settle: .milliseconds(50)) { changes += 1 }
    defer { withExtendedLifetime(monitor) {} }
    func waitFor(_ expected: Int) async throws {
        for _ in 0..<100 {
            if changes >= expected { break }
            try await Task.sleep(for: .milliseconds(20))
        }
        try await Task.sleep(for: .milliseconds(100))
        guard changes == expected else { throw Stop("Expected \(expected) callbacks, saw \(changes)") }
    }
    _ = try Data(contentsOf: paths.db)
    try Data([1]).write(to: URL(fileURLWithPath: paths.db.path + "-shm"))
    try await waitFor(0)
    try Data([1]).write(to: wal)
    try await waitFor(1)
    for size in 2...8 { try Data(repeating: 9, count: size).write(to: wal) }
    try await waitFor(2)
    try Data([2]).write(to: paths.settings, options: .atomic)
    try await waitFor(3)
    try Data([2,3]).write(to: paths.settings)
    try await waitFor(4)
    try Data([1,2,3]).write(to: paths.db)
    try await waitFor(5)
    try fm.removeItem(at: wal)
    try await waitFor(6)
    try Data([1,2,3]).write(to: wal)
    try await waitFor(7)
    // Returning from Settings retries even without a file change.
    monitor.settingsDidClose()
    monitor.settingsDidClose()
    try await waitFor(8)
    monitor.settingsDidClose()
    try Data([3]).write(to: paths.settings, options: .atomic)
    try await waitFor(9)
    print("Passed file notifications, write coalescing, WAL recreation and Settings recovery.")
}
