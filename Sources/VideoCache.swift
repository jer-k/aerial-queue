import Foundation
import Darwin

enum Cleanup: String {
    case trash, permanent

    func remove(_ url: URL) throws {
        switch self {
        case .trash:
            try FileManager.default.trashItem(at: url, resultingItemURL: nil)
        case .permanent:
            // Unlink a single directory entry. Never recursively remove a folder.
            guard unlink(url.path) == 0 else {
                throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno),
                              userInfo: [NSFilePathErrorKey: url.path])
            }
        }
    }

    func summary(_ number: Int) -> String {
        let videos = number == 1 ? "1 video" : "\(number) videos"
        return self == .permanent ? "Permanently deleted \(videos)." : "Moved \(videos) to Trash."
    }
}

struct MovieFile: Equatable {
    let inode: ino_t
    let bytes: Int
    let seconds: Int
    let nanos: Int
    let singleLink: Bool

    init(_ url: URL) throws {
        var info = stat()
        guard lstat(url.path, &info) == 0, info.st_mode & S_IFMT == S_IFREG,
              info.st_size > 0 else { throw Stop("Unexpected or empty file at \(url.lastPathComponent).") }
        inode = info.st_ino
        bytes = Int(info.st_size)
        seconds = info.st_mtimespec.tv_sec
        nanos = info.st_mtimespec.tv_nsec
        singleLink = info.st_nlink == 1
    }
}

struct Locations {
    let library: URL
    static let live = Locations(library: FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library"))
    var base: URL { library.appendingPathComponent("Application Support/com.apple.wallpaper") }
    var folder: URL { base.appendingPathComponent("aerials/videos") }
    var db: URL { library.appendingPathComponent("Containers/com.apple.wallpaper.extension.aerials/Data/Library/Application Support/Shuffle/ShuffleOrder.db") }
    var settings: URL { base.appendingPathComponent("Store/Index.plist") }
    var catalog: URL { base.appendingPathComponent("aerials/manifest/entries.json") }
    func thumbnail(_ id: String) -> URL { base.appendingPathComponent("aerials/thumbnails/\(id).png") }
    func video(_ id: String) -> URL { folder.appendingPathComponent(id + ".mov") }
}

struct Snapshot {
    let paths: Locations
    let count: Int
    let mode: Frequency
    let lastSet: Date?
    let catalog: Data
    let assets: [String: Manifest.Asset]
    let files: [String: MovieFile]
    let shuffle: Shuffle
    let builtIn: Set<String>
    let plan: Plan
    let extras: [String]
    let checked = Date()

    var frequency: String { mode.intervalHours.map { "Every \($0) hours" } ?? "Continuous" }
    var maximum: Int { assets.count - builtIn.count }
    var total: Int { files.values.reduce(0) { $0 + $1.bytes } }
    func size(_ ids: [String]) -> Int { ids.reduce(0) { $0 + (files[$1]?.bytes ?? 0) } }
    var selected: Int { size(plan.movies) }
    var outside: Int { size(extras) }
    var canTrim: Bool { plan.movies.count == count && plan.missing.isEmpty && !extras.isEmpty }
    func label(_ id: String) -> String { assets[id]?.accessibilityLabel ?? id }

    init(paths: Locations, count: Int, mode: Frequency, catalog: Data, shuffle: Shuffle,
         opened: Set<String>, builtIn: Set<String>, lastSet: Date? = nil) throws {
        self.paths = paths
        self.count = count
        self.mode = mode
        self.lastSet = lastSet
        self.catalog = catalog
        self.shuffle = shuffle
        self.builtIn = builtIn
        var entries = [String: Manifest.Asset]()
        for asset in try JSONDecoder().decode(Manifest.self, from: catalog).assets where asset.includeInShuffle {
            guard UUID(uuidString: asset.id)?.uuidString == asset.id, entries[asset.id] == nil
            else { throw Stop("Unexpected ID in Aerial catalog.") }
            entries[asset.id] = asset
        }
        assets = entries
        guard paths.folder.resolvingSymlinksInPath().standardizedFileURL.path == paths.folder.standardizedFileURL.path
        else { throw Stop("The Aerial videos directory is redirected.") }
        var inventory = [String: MovieFile]()
        for url in try FileManager.default.contentsOfDirectory(at: paths.folder, includingPropertiesForKeys: nil)
            where url.pathExtension == "mov" {
            let id = url.deletingPathExtension().lastPathComponent
            guard entries[id] != nil, !builtIn.contains(id) else { continue }
            inventory[id] = try MovieFile(url)
        }
        files = inventory
        let selection = try Plan(shuffle: shuffle, eligible: Set(entries.keys), opened: opened,
                                 count: count, builtIn: builtIn, cached: Set(inventory.keys))
        plan = selection
        let protected = Set(selection.window).union(opened).union(builtIn)
        extras = shuffle.order.filter {
            !protected.contains($0) && inventory[$0]?.singleLink == true && (try? movieURL(entries[$0]?.movie)) != nil
        }
    }

    func maintenanceMessage(using method: Cleanup) -> String {
        let action = method == .permanent
            ? "permanently deletes all other downloaded Aerials. This cannot be undone."
            : "moves all other downloaded Aerials to Trash."
        let sync = "Aerial Queue syncs now and whenever your wallpaper changes. It fills your queue first, then \(action)"
        guard plan.movies.count == count else {
            return sync + "\n\nCleanup will wait for the next shuffle."
        }
        guard !extras.isEmpty else { return sync }
        let videos = extras.count == 1 ? "1 video" : "\(extras.count) videos"
        return sync + "\n\nOutside your queue now · \(videos) (\(gb(outside)))"
    }

    func confirmSameQueue(_ other: Snapshot) throws {
        guard paths.folder == other.paths.folder, mode == other.mode, lastSet == other.lastSet, count == other.count,
              catalog == other.catalog, shuffle == other.shuffle, plan.window == other.plan.window else {
            throw Stop("The queue changed. Refresh and review the new selection.")
        }
    }

    // No suspension between the last identity check and removal.
    func retire(_ id: String, against latest: Snapshot, remove: (URL) throws -> Void) throws {
        try checkRemoval(id, against: latest)
        let url = paths.video(id)
        guard try MovieFile(url) == files[id] else { throw Stop("Movie replaced during review.") }
        try Task.checkCancellation()
        try remove(url)
    }

    func checkRemoval(_ id: String, against latest: Snapshot) throws {
        try confirmSameQueue(latest)
        guard canTrim, latest.canTrim, extras.contains(id), latest.extras.contains(id),
              files[id] == latest.files[id],
              plan.movies.allSatisfy({ files[$0] == latest.files[$0] }) else {
            throw Stop("The cache changed or the queue is incomplete. Review it again.")
        }
    }
}

// Disk access and lsof run off the UI thread. Only one operation runs at a time in the app.
actor VideoCache {
    let paths: Locations
    private let load: @Sendable (Locations, Int) throws -> Snapshot

    init(paths: Locations = .live, load: @escaping @Sendable (Locations, Int) throws -> Snapshot = VideoCache.readNative) {
        self.paths = paths
        self.load = load
    }

    func read(_ count: Int) throws -> Snapshot {
        let state = try load(paths, count)
        guard state.paths.folder == paths.folder, state.count == count else { throw Stop("Unexpected Aerial queue.") }
        return state
    }

    private static func readNative(_ paths: Locations, _ count: Int) throws -> Snapshot {
        let settings = try confirmSettings(paths.settings)
        let data = try Data(contentsOf: paths.catalog)
        let opened = try openMovies(in: paths.folder)
        let shuffle = try readShuffle(paths.db, open: opened)
        let builtIn: Set<String> = FileManager.default.isReadableFile(atPath: tahoeFile) ? [tahoeDay] : []
        let result = try Snapshot(paths: paths, count: count, mode: settings.mode, catalog: data, shuffle: shuffle,
                                  opened: opened, builtIn: builtIn.intersection(shuffle.order), lastSet: settings.lastSet)
        guard try confirmSettings(paths.settings) == settings,
              try readShuffle(paths.db, open: openMovies(in: paths.folder)) == shuffle
        else { throw Stop("Aerials is switching movies. Please refresh in a few seconds.") }
        return result
    }

    func fill(_ original: Snapshot, progress: @Sendable (String) async -> Void) async throws -> Snapshot {
        guard !original.plan.missing.isEmpty else { return original }
        for id in original.plan.missing {
            try Task.checkCancellation()
            let latest = try read(original.count)
            try original.confirmSameQueue(latest)
            guard latest.plan.missing.contains(id) else { continue }
            await progress("Downloading \(latest.label(id))")
            _ = try await downloadMovie(latest.assets[id]?.movie, to: paths.video(id)) {
                try await original.confirmSameQueue(self.read(original.count))
            }
        }
        let result = try read(original.count)
        try original.confirmSameQueue(result)
        guard result.plan.missing.isEmpty else { throw Stop("Some videos are still missing. Refresh to retry.") }
        return result
    }

    // Manual and automatic cleanup use the same complete, verified queue.
    func clean(_ original: Snapshot, using method: Cleanup,
               progress: @Sendable (String) async -> Void) async throws -> Snapshot {
        guard original.paths.folder == paths.folder else { throw Stop("Unknown cache directory.") }
        guard original.canTrim else { return original }
        for (n, id) in original.extras.enumerated() {
            let position = "\(n + 1) of \(original.extras.count)"
            await progress(method == .permanent ? "Deleting \(position) permanently" : "Moving \(position) to Trash")
            try Task.checkCancellation()
            try original.retire(id, against: read(original.count), remove: method.remove)
        }
        return try read(original.count)
    }
}
