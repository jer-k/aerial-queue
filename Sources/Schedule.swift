import Foundation
import Darwin

extension Frequency {
    // Continuous shuffle advances as movies play. It has no fixed time coverage.
    var intervalHours: Int? {
        switch self {
        case .twiceDaily: 12
        case .continuous: nil
        }
    }

    var coverage: (hours: Int, day: Int, week: Int)? {
        guard let hours = intervalHours else { return nil }
        return (hours, (24 + hours - 1) / hours, (168 + hours - 1) / hours)
    }
}

enum CheckSchedule {
    // LastSet may be newer when returning to a pre-existing shuffle order.
    // This is a safety check, never a prediction used to advance the queue.
    static func delay(mode: Frequency, changed: Date, lastSet: Date?, now: Date) -> TimeInterval {
        guard let hours = mode.intervalHours else { return 15 * 60 }
        let period = TimeInterval(hours * 3600)
        let anchor = [changed, lastSet].compactMap { $0 }.filter { $0 <= now }.max() ?? now
        let elapsed = now.timeIntervalSince(anchor)
        // Allow the native transition to settle before inspecting open movies.
        return period - elapsed.truncatingRemainder(dividingBy: period) + 10
    }

    static func retry(afterFailures count: Int) -> TimeInterval {
        switch count {
        case ...1: 15
        case 2: 120
        case 3: 900
        default: 3600
        }
    }
}

// Watch both SQLite files and the settings file. Directory notifications catch
// a new WAL or an atomic replacement of Index.plist. Ignore unrelated writes
// (in particular, SQLite's shared-memory bookkeeping during read-only checks).
@MainActor
final class ShuffleMonitor {
    private final class Watch {
        let source: DispatchSourceFileSystemObject
        init?(_ url: URL, changed: @escaping @Sendable () -> Void) {
            let fd = open(url.path, O_EVTONLY | O_CLOEXEC)
            guard fd >= 0 else { return nil }
            source = DispatchSource.makeFileSystemObjectSource(
                fileDescriptor: fd, eventMask: [.write, .extend, .rename, .delete, .revoke], queue: .main)
            source.setEventHandler(handler: changed)
            source.setCancelHandler { close(fd) }
            source.resume()
        }
        deinit { source.cancel() }
    }

    private let files: [URL]
    private var watches: [Watch] = []
    private var versions: [MovieFile?] = []
    private var pending: Task<Void, Never>?
    private var forceCheck = false
    private let settle: Duration
    private let onChange: @MainActor () -> Void

    init(paths: Locations, settle: Duration = .seconds(3), onChange: @escaping @MainActor () -> Void) {
        files = [paths.settings, paths.db, URL(fileURLWithPath: paths.db.path + "-wal")]
        self.settle = settle
        self.onChange = onChange
        attach()
        versions = files.map { try? MovieFile($0) }
    }

    func attach() {
        let urls = Set(files + files.map { $0.deletingLastPathComponent() })
        watches = urls.compactMap { url in
            Watch(url) { [weak self] in
                Task { @MainActor in self?.notified() }
            }
        }
    }

    // Leaving Settings can resolve a permission or setup issue without
    // touching a watched file. Coalesce this with any pending file events.
    func settingsDidClose() {
        forceCheck = true
        notified()
    }

    private func notified() {
        pending?.cancel()
        pending = Task { [weak self, settle] in
            do { try await Task.sleep(for: settle) } catch { return }
            guard let self else { return }
            self.attach()
            let updated = self.files.map { try? MovieFile($0) }
            guard self.forceCheck || self.versions != updated else { return }
            self.forceCheck = false
            self.versions = updated
            self.onChange()
        }
    }
}
