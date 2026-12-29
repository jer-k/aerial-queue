import SwiftUI

@MainActor
final class Model: ObservableObject {
    enum Action { case refresh, fill, trim(Snapshot, Cleanup) }
    @Published private(set) var state: Snapshot?
    @Published private(set) var count = 14
    @Published private(set) var cleanup = Cleanup.trash
    @Published private(set) var automatic = false
    @Published var progress: String?
    @Published private(set) var downloading = false
    @Published var problem: String?
    @Published var note: String?
    @Published var confirmAuto = false { didSet { resumePendingCheck() } }
    @Published private(set) var nextCheck: Date?
    private var monitor: ShuffleMonitor?
    private var checkPending = false
    private var failures = 0
    private let cache: VideoCache
    private let prefs: UserDefaults
    private var needsConfirmation = false
    private var task: Task<Void, Never>?
    private var timer: Task<Void, Never>?
    init(cache: VideoCache = VideoCache(), prefs: UserDefaults = .standard) {
        self.cache = cache
        self.prefs = prefs
        count = max(1, prefs.object(forKey: "count") as? Int ?? 14)
        cleanup = Cleanup(rawValue: prefs.string(forKey: "cleanup") ?? "") ?? .trash
        // Earlier builds only asked permission to remove past queue members.
        // Never apply that narrower approval to the rest of the library.
        let wasEnabled = prefs.bool(forKey: "auto")
        automatic = wasEnabled && prefs.string(forKey: "approvedCleanup") == cleanup.rawValue
            && prefs.integer(forKey: "approvedQueueCount") == count
        needsConfirmation = wasEnabled && !automatic
        monitor = ShuffleMonitor(paths: cache.paths) { [weak self] in self?.check() }
        check()
    }

    private func check() {
        guard task == nil, !confirmAuto else {
            checkPending = true
            return
        }
        checkPending = false
        run(.refresh, quiet: true)
    }

    func returnedFromSettings() {
        if state == nil { monitor?.settingsDidClose() }
    }

    private func resumePendingCheck() {
        guard checkPending, !confirmAuto else { return }
        // Give the action that dismissed the alert a chance to start first.
        Task { [weak self] in
            guard let self, self.checkPending else { return }
            self.check()
        }
    }

    private func scheduleNextCheck() {
        timer?.cancel()
        if checkPending {
            resumePendingCheck()
            return
        }
        let now = Date()
        let delay: TimeInterval
        if let state, problem == nil || !automatic {
            failures = 0
            delay = CheckSchedule.delay(mode: state.mode, changed: state.shuffle.changed,
                                        lastSet: state.lastSet, now: now)
        } else {
            failures += 1
            monitor?.attach()
            delay = CheckSchedule.retry(afterFailures: failures)
        }
        nextCheck = now.addingTimeInterval(delay)
        timer = Task { [weak self] in
            // ContinuousClock includes time asleep, so an overdue check runs on wake.
            do { try await Task.sleep(for: .seconds(delay), clock: .continuous) }
            catch { return }
            self?.check()
        }
    }

    func setCount(_ value: Int) {
        guard task == nil, count != value else { return }
        count = value
        prefs.set(value, forKey: "count")
        setAuto(false)
        run(.refresh)
    }
    func setCleanup(_ method: Cleanup) {
        guard task == nil, !confirmAuto, cleanup != method else { return }
        setAuto(false)
        cleanup = method
        prefs.set(method.rawValue, forKey: "cleanup")
        note = nil
    }
    func setAuto(_ on: Bool) {
        needsConfirmation = false
        prefs.removeObject(forKey: "ready")
        prefs.set(on ? cleanup.rawValue : nil, forKey: "approvedCleanup")
        prefs.set(on ? count : nil, forKey: "approvedQueueCount")
        automatic = on
        prefs.set(on, forKey: "auto")
        if on { run(.refresh) }
    }
    func stop() {
        task?.cancel()
        if automatic { setAuto(false) }
    }
    var busy: Bool { progress != nil }
    var needsAttention: Bool { problem != nil || confirmAuto }
    var menuSymbol: String {
        if downloading { return "arrow.down.circle" }
        if needsAttention { return "exclamationmark.triangle" }
        return automatic ? "mountain.2.fill" : "mountain.2"
    }

    func requestAutomatic(_ enabled: Bool) {
        guard !busy, !confirmAuto else { return }
        if enabled {
            if state != nil && !automatic { confirmAuto = true }
        } else {
            setAuto(false)
        }
    }

    func run(_ action: Action, quiet: Bool = false) {
        guard task == nil else { return }
        if case .trim = action, automatic { return }
        if !quiet { note = nil }
        progress = "Checking Aerials"
        task = Task {
            defer {
                task = nil
                downloading = false
                progress = nil
                if needsConfirmation, state != nil, problem == nil {
                    needsConfirmation = false
                    confirmAuto = true
                }
                scheduleNextCheck()
            }
            do {
                var current = try await cache.read(count)
                try Task.checkCancellation()
                let update: @Sendable (String) async -> Void = { [weak self] text in
                    await MainActor.run { self?.progress = text }
                }
                switch action {
                case .refresh where !automatic: break
                case .trim(let reviewed, let method):
                    try reviewed.confirmSameQueue(current)
                    current = try await cache.clean(reviewed, using: method, progress: update)
                    note = method.summary(reviewed.extras.count)
                case .fill, .refresh:
                    let added = current.plan.missing.count
                    downloading = added > 0
                    current = try await cache.fill(current, progress: update)
                    downloading = false
                    if added > 0 { note = "Filled \(added) missing spots in the queue." }
                    if automatic, current.canTrim {
                        let removing = current.extras.count
                        current = try await cache.clean(current, using: cleanup, progress: update)
                        note = cleanup.summary(removing)
                    }
                }
                state = current
                problem = nil
            } catch {
                state = try? await cache.read(count)
                problem = error is CancellationError ? "Stopped. Changes already completed are preserved." : String(describing: error)
                note = nil
            }
        }
    }
}
