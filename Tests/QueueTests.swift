import Foundation
import Carbon.HIToolbox
// Standalone runner for the Command Line Tools, which omit XCTest and Swift Testing.
private func expect(_ value: @autoclosure () throws -> Bool, line: UInt = #line) throws {
    guard try value() else { throw Stop("Failed expectation at line \(line)") }
}
private func rejects(_ run: () throws -> Void, line: UInt = #line) throws {
    do { try run() } catch is Stop { return }
    throw Stop("Expected refusal at line \(line)")
}

private struct Fixture {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).resolvingSymlinksInPath()
    let ids: [String]
    init(size: Int = 6) {
        ids = (0..<size).map { _ in UUID().uuidString }
    }
    var paths: Locations { Locations(library: root) }
    func write(_ index: Int) throws {
        try Data([1,2,3]).write(to: paths.video(ids[index]), options: .atomic)
    }
    func prepare() throws {
        try FileManager.default.createDirectory(at: paths.folder, withIntermediateDirectories: true)
        for i in ids.indices { try write(i) }
    }
    func snapshot(_ first: Int = 0, count: Int = 2, mode: Frequency = .twiceDaily) throws -> Snapshot {
        let json = ids.map { ["id":$0,"includeInShuffle":true,"accessibilityLabel":"Fixture",
                              "url-4K-SDR-240FPS":"https://sylvan.apple.com/itunes-assets/movie.mov"] as [String:Any] }
        let catalog = try JSONSerialization.data(withJSONObject: ["assets":json],options: .sortedKeys)
        let shuffle = Shuffle(current: ids[first],order: ids,changed: .distantPast)
        return try Snapshot(paths: paths,count: count,mode: mode,catalog: catalog,shuffle: shuffle,
                            opened: [ids[first]],builtIn: [ids[4]])
    }
    func clean() { try? FileManager.default.removeItem(at: root) }
}

func rotation() throws {
    let f = Fixture()
    try f.prepare()
    defer { f.clean() }
    let initial = try f.snapshot()
    try expect(initial.extras == [f.ids[2],f.ids[3],f.ids[5]])
    try expect(try f.snapshot(1).extras == [f.ids[0],f.ids[3],f.ids[5]])
    try expect(try !f.snapshot(5).canTrim)
    try rejects { try initial.confirmSameQueue(f.snapshot(count: 3)) }
    try rejects { try initial.confirmSameQueue(f.snapshot(mode: .continuous)) }
    try rejects { try initial.checkRemoval(f.ids[1], against: initial) }
    try rejects { try initial.checkRemoval(f.ids[2], against: f.snapshot(1)) }
    try initial.checkRemoval(f.ids[2], against: f.snapshot())
    try f.write(0)
    try rejects { try initial.checkRemoval(f.ids[3], against: f.snapshot()) }
}

func missingReplacement() throws {
    let f = Fixture()
    try f.prepare()
    defer { f.clean() }
    try FileManager.default.removeItem(at: f.paths.video(f.ids[2]))
    let shuffled = try f.snapshot(1)
    try expect(shuffled.plan.missing == [f.ids[2]])
    try expect(!shuffled.canTrim)
    try f.write(2)
    let updated = try f.snapshot(1)
    try expect(updated.canTrim && updated.extras.contains(f.ids[0]))
}

func refusesUnknownOrReplacedFiles() throws {
    let f = Fixture()
    try f.prepare()
    defer { f.clean() }
    let fm = FileManager.default
    let other = f.paths.video(UUID().uuidString)
    try Data([1]).write(to: other)
    let initial = try f.snapshot()
    try expect(initial.files.count == 5)
    try f.write(2)
    try rejects { try initial.retire(f.ids[2], against: initial, remove: Cleanup.permanent.remove) }
    try expect(fm.fileExists(atPath: f.paths.video(f.ids[2]).path))
    try rejects { try initial.checkRemoval(f.ids[2], against: f.snapshot()) }
    try fm.linkItem(at: f.paths.video(f.ids[2]), to: f.root.appendingPathComponent("linked"))
    try expect(try !f.snapshot().extras.contains(f.ids[2]))
    try fm.removeItem(at: f.paths.video(f.ids[3]))
    try fm.createSymbolicLink(at: f.paths.video(f.ids[3]), withDestinationURL: other)
    try rejects { _ = try f.snapshot() }
}
// Rehearse the full keep-14 operation with tiny, generated files. Nothing in
// the actual wallpaper directory or Finder Trash is opened or moved.
func rehearsal(_ method: Cleanup) throws {
    let f = Fixture(size: 113)
    try f.prepare()
    defer { f.clean() }
    let bin = f.root.appendingPathComponent("retired")
    let fm = FileManager.default
    try fm.createDirectory(at: bin, withIntermediateDirectories: false)
    let before = try f.snapshot(39, count: 14)
    try expect(before.extras.count == 98)
    func remove(_ url: URL) throws {
        if method == .permanent { return try method.remove(url) }
        try fm.moveItem(at: url, to: bin.appendingPathComponent(url.lastPathComponent))
    }
    try rejects { try before.retire(f.ids[39], against: before, remove: remove) }
    try rejects { try before.retire(f.ids[4], against: before, remove: remove) }
    try rejects { try before.retire(f.ids[0], against: f.snapshot(40, count: 14), remove: remove) }
    for id in before.extras {
        try before.retire(id, against: f.snapshot(39, count: 14), remove: remove)
    }
    let after = try f.snapshot(39, count: 14)
    try expect(after.files.count == 14 && after.plan.missing.isEmpty)
    let changed = try f.snapshot(40, count: 14)
    try expect(changed.plan.missing == [f.ids[53]] && !changed.canTrim)
    try rejects { try changed.retire(f.ids[39], against: changed, remove: remove) }
    try f.write(53)
    let filled = try f.snapshot(40, count: 14)
    let retired = filled.extras
    try expect(retired == [f.ids[39]])
    try filled.retire(retired[0], against: f.snapshot(40, count: 14), remove: remove)
    let final = try f.snapshot(40, count: 14)
    try expect(final.files.count == 14 && final.plan.missing.isEmpty)
    try expect(fm.contentsOfDirectory(atPath: bin.path).count == (method == .permanent ? 0 : 99))
    try expect(Set(final.files.keys) == Set(f.ids[40...53]))
    try expect(fm.fileExists(atPath: f.paths.video(f.ids[4]).path))
    try expect(!fm.fileExists(atPath: f.paths.video(f.ids[39]).path))
    print("\(method) rehearsal passed. Kept 14 of 112, rotated, filled one, retired one.")
}

@MainActor
private func automaticMaintenance() async throws {
    let f = Fixture(size: 113)
    try f.prepare()
    defer { f.clean() }
    let domain = "QueueTests." + UUID().uuidString
    let prefs = UserDefaults(suiteName: domain)!
    defer { prefs.removePersistentDomain(forName: domain) }
    prefs.set(14, forKey: "count")
    prefs.set("permanent", forKey: "cleanup")
    prefs.set("permanent", forKey: "approvedCleanup")
    prefs.set(true, forKey: "auto")
    func launch(_ first: Int) -> Model {
        Model(cache: VideoCache(paths: f.paths) { _, count in
            try f.snapshot(first, count: count)
        }, prefs: prefs)
    }
    func finish(_ model: Model) async throws {
        let deadline = ContinuousClock.now + .seconds(15)
        while model.busy && ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(10)) }
        try expect(!model.busy && model.problem == nil)
    }

    // Upgrading a previously enabled installation must not remove anything.
    let legacy = launch(39)
    try await finish(legacy)
    try expect(!legacy.automatic && legacy.confirmAuto)
    let initial = try f.snapshot(39, count: 14)
    try expect(initial.extras.count == 98)
    try expect(initial.maintenanceMessage(using: .permanent).contains("98 videos"))
    try expect(initial.maintenanceMessage(using: .trash).contains("Trash"))
    legacy.confirmAuto = false
    legacy.setAuto(false)
    let model = launch(39)
    try await finish(model)
    try expect(!model.automatic && !model.confirmAuto && model.state?.extras.count == 98)

    // The same action as the destructive button starts the first cleanup.
    try expect(model.menuSymbol == "mountain.2" && !model.needsAttention)
    model.requestAutomatic(true)
    try expect(model.confirmAuto && !model.automatic && model.needsAttention)
    try expect(model.menuSymbol == "exclamationmark.triangle")
    try expect(!prefs.bool(forKey: "auto") && model.state?.extras.count == 98)
    model.setAuto(true)
    model.confirmAuto = false
    try await finish(model)
    try expect(model.automatic && model.state?.extras.isEmpty == true)
    try expect(model.menuSymbol == "mountain.2.fill" && !model.needsAttention)
    try expect(Set(try f.snapshot(39, count: 14).files.keys) == Set(f.ids[39...52]))

    // A later rotation includes a newly cached extra that never entered the queue.
    try f.write(53)
    try f.write(10)
    let resumed = launch(40)
    try await finish(resumed)
    try expect(resumed.automatic && !resumed.confirmAuto)
    try expect(Set(try f.snapshot(40, count: 14).files.keys) == Set(f.ids[40...53]))
    try f.write(11)
    resumed.run(.refresh)
    try await finish(resumed)
    try expect(try f.snapshot(40, count: 14).extras.isEmpty)
    // No cleanup during a short end-of-shuffle window.
    try f.write(112)
    let end = launch(112)
    try await finish(end)
    try expect(end.automatic && end.state?.files.count == 15)
    end.setCount(1)
    try await finish(end)
    try expect(!end.automatic && end.state?.files.count == 15)
    try expect(!prefs.bool(forKey: "auto") && prefs.object(forKey: "approvedQueueCount") == nil)
    resumed.requestAutomatic(false)
    try expect(!resumed.automatic && resumed.menuSymbol == "mountain.2")
    print("Automatic cleanup passed. Upgrade, cancel, confirm, restart, refresh and end of shuffle verified.")
}

@MainActor
private func setupRecovery() async throws {
    let f = Fixture(size: 18)
    try f.prepare()
    defer { f.clean() }
    let domain = "QueueTests." + UUID().uuidString
    let prefs = UserDefaults(suiteName: domain)!
    defer { prefs.removePersistentDomain(forName: domain) }
    let ready = f.root.appendingPathComponent("ready")
    let model = Model(cache: VideoCache(paths: f.paths) { _, count in
        guard FileManager.default.fileExists(atPath: ready.path) else { throw Stop("Setup required") }
        return try f.snapshot(count: count)
    }, prefs: prefs)
    let deadline = ContinuousClock.now + .seconds(8)
    while model.busy && ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(20)) }
    try expect(model.state == nil && model.needsAttention && model.menuSymbol == "exclamationmark.triangle")
    model.requestAutomatic(true)
    try expect(!model.confirmAuto && !model.automatic)

    // No watched file changes. The first scheduled retry is still 15 seconds away.
    try Data([1]).write(to: ready)
    model.returnedFromSettings()
    while model.state == nil && ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(20)) }
    try expect(model.state != nil && !model.needsAttention && model.menuSymbol == "mountain.2")
    print("Passed recovery from unavailable Aerials after leaving System Settings.")
}

@MainActor
private func launchTests() throws {
    let event = NSAppleEventDescriptor(eventClass: kCoreEventClass, eventID: kAEOpenApplication,
                                       targetDescriptor: nil, returnID: -1, transactionID: 0)
    try expect(!AppDelegate.isLoginLaunch(nil))
    try expect(!AppDelegate.isLoginLaunch(event))
    event.setParam(NSAppleEventDescriptor(enumCode: keyAELaunchedAsLogInItem), forKeyword: keyAEPropData)
    try expect(AppDelegate.isLoginLaunch(event))
    print("Passed manual and login launch detection.")
}

@main
struct Tests {
    static func main() async throws {
        try launchTests()
        try scheduleTests()
        try await monitorTests()
        try await setupRecovery()
        try testPreview()
        try rehearsal(.trash)
        try rehearsal(.permanent)
        try rotation()
        try missingReplacement()
        try refusesUnknownOrReplacedFiles()
        let f = Fixture()
        try f.prepare()
        defer { f.clean() }
        let all = try f.snapshot(3, count: 5)
        try expect(all.plan.movies.count == 5 && all.extras.isEmpty)
        try expect(all.plan.window.first == f.ids[3])
        try await automaticMaintenance()
        print("Queue rotation, persistence, full catalog, missing downloads and file protection passed.")
    }
}
