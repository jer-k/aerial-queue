import AVFoundation
import Foundation
import SQLite3

struct Stop: Error, CustomStringConvertible {
    let description: String
    init(_ reason: String) { description = reason }
}

struct Manifest: Decodable {
    struct Asset: Decodable {
        let id: String
        let accessibilityLabel: String
        let includeInShuffle: Bool
        let movie: String?
        enum CodingKeys: String, CodingKey {
            case id, accessibilityLabel, includeInShuffle
            case movie = "url-4K-SDR-240FPS"
        }
    }
    let assets: [Asset]
}

struct Shuffle: Equatable {
    let current: String
    let order: [String]
    let changed: Date

    func preview(eligible: Set<String>, open: Set<String>, count: Int,
                 builtIn: Set<String> = []) throws -> [String] {
        guard order.count == eligible.count, Set(order) == eligible,
              let start = order.firstIndex(of: current) else {
            throw Stop("The shuffle order and catalog disagree.")
        }
        guard open == [current] else {
            throw Stop("Could not confirm a single matching open movie. Retry after the transition.")
        }
        let maximum = eligible.subtracting(builtIn).count
        guard count > 0, count <= maximum else {
            throw Stop("Choose a count from 1 through \(maximum) for this catalog.")
        }
        // For All, include earlier movies as library entries, not predictions.
        if count == maximum {
            return Array(order[start...]) + Array(order[..<start])
        }
        // A reshuffle may produce a different order. Never wrap to the beginning.
        var remaining = count
        var result: [String] = []
        for id in order[start...] {
            result.append(id)
            if !builtIn.contains(id) { remaining -= 1 }
            if remaining == 0 { break }
        }
        return result
    }
}

func readShuffle(_ url: URL, open: Set<String>) throws -> Shuffle {
    // Changing the frequency can leave multiple valid orders in the database.
    // Use the movie held by the extension to distinguish them, never row age.
    guard open.count == 1, let active = open.first else {
        throw Stop("Cannot identify one active movie. Retry after the transition.")
    }
    var db: OpaquePointer?
    let status = sqlite3_open_v2(url.path, &db, SQLITE_OPEN_READONLY, nil)
    defer { sqlite3_close(db) }
    guard status == SQLITE_OK else { throw Stop("Cannot read the Aerials shuffle database. Check macOS access for Aerial Queue, then refresh.") }
    // Use SQLite so committed changes in the live write-ahead log are visible.
    let sql = "SELECT ZCURRENTID, ZITEMIDS, ZDATEMODIFIED FROM ZPERSISTENTSHUFFLEORDER WHERE ZCURRENTID = ? LIMIT 2"
    var stmt: OpaquePointer?
    guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else {
        throw Stop("Unrecognized shuffle database schema.")
    }
    defer { sqlite3_finalize(stmt) }
    let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
    guard sqlite3_bind_text(stmt, 1, active, -1, transient) == SQLITE_OK else {
        throw Stop("Cannot match the active movie.")
    }
    guard sqlite3_step(stmt) == SQLITE_ROW, let text = sqlite3_column_text(stmt, 0),
          let blob = sqlite3_column_blob(stmt, 1) else { throw Stop("No active shuffle record.") }
    let current = String(cString: text)
    let data = Data(bytes: blob, count: Int(sqlite3_column_bytes(stmt, 1)))
    let changed = Date(timeIntervalSinceReferenceDate: sqlite3_column_double(stmt, 2))
    guard sqlite3_step(stmt) == SQLITE_DONE else { throw Stop("Ambiguous shuffle records.") }
    guard let order = try NSKeyedUnarchiver.unarchivedObject(
        ofClasses: [NSArray.self, NSString.self], from: data) as? [String]
    else { throw Stop("Unknown playlist encoding.") }
    return Shuffle(current: current, order: order, changed: changed)
}

enum Frequency: String {
    case twiceDaily = "shuffle_every_12_hours"
    case continuous = "shuffle_continuously"
}

struct ShuffleSettings: Equatable {
    let mode: Frequency
    let lastSet: Date?
}

func confirmSettings(_ file: URL) throws -> ShuffleSettings {
    typealias Dict = [String: Any]
    func dict(_ data: Data) throws -> Dict {
        try PropertyListSerialization.propertyList(from: data, format: nil) as? Dict ?? [:]
    }
    let index = try dict(Data(contentsOf: file))
    guard let global = index["AllSpacesAndDisplays"] as? Dict,
          global["Type"] as? String == "linked",
          (index["Displays"] as? Dict)?.isEmpty == true, (index["Spaces"] as? Dict)?.isEmpty == true,
          let linked = global["Linked"] as? Dict, let content = linked["Content"] as? Dict,
          let choices = content["Choices"] as? [Dict], choices.count == 1,
          choices[0]["Provider"] as? String == "com.apple.wallpaper.choice.aerials",
          let config = choices[0]["Configuration"] as? Data,
          try dict(config)["assetID"] as? String == "shuffle-all-aerials",
          let options = content["EncodedOptionValues"] as? Data,
          let values = try dict(options)["values"] as? Dict,
          let frequency = values["aerialShuffleFrequency"] as? Dict,
          let picker = frequency["picker"] as? Dict, let option = picker["_0"] as? Dict,
          let id = option["id"] as? String, let mode = Frequency(rawValue: id) else {
        throw Stop("Expected linked Shuffle All Aerials on a supported interval without display overrides.")
    }
    return ShuffleSettings(mode: mode, lastSet: linked["LastSet"] as? Date)
}

// Tahoe ships this asset on the system volume, outside the downloadable cache.
let tahoeDay = "4C108785-A7BA-422E-9C79-B0129F1D5550"
let tahoeFile = "/System/Library/Desktop Pictures/.wallpapers/Tahoe Day/Tahoe Day.mov"

func openMovies(in folder: URL) throws -> Set<String> {
    let task = Process(), pipe = Pipe()
    task.executableURL = URL(fileURLWithPath: "/usr/sbin/lsof")
    task.arguments = ["-nP", "-c", "WallpaperAerial", "-Fn"]
    task.standardOutput = pipe
    try task.run()
    let output = pipe.fileHandleForReading.readDataToEndOfFile()
    task.waitUntilExit()
    guard task.terminationStatus == 0 else { throw Stop("Cannot inspect open Aerial videos.") }
    let prefix = "n" + folder.path + "/"
    return Set(String(decoding: output, as: UTF8.self).split(separator: "\n").compactMap {
        if $0 == "n" + tahoeFile { return tahoeDay }
        guard $0.hasPrefix(prefix), $0.hasSuffix(".mov") else { return nil }
        return String($0.dropFirst(prefix.count).dropLast(4))
    })
}

func gb(_ bytes: Int) -> String { String(format: "%.2f GB", Double(bytes) / 1e9) }

func movieURL(_ value: String?) throws -> URL {
    guard let value, let url = URL(string: value),
          url.scheme == "https", url.host == "sylvan.apple.com", url.port == nil,
          url.user == nil, url.password == nil, url.query == nil, url.fragment == nil,
          url.path.hasPrefix("/itunes-assets/"), url.pathExtension == "mov" else {
        throw Stop("The catalog does not contain a supported Apple movie URL.")
    }
    return url
}

final class DirectDownload: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest,
                    completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

// Exclusive link creation publishes only a complete file. If macOS filled the
// same slot while we were downloading, its copy remains untouched.
func install(_ temporary: URL, at destination: URL) throws -> Bool {
    if Darwin.link(temporary.path, destination.path) == 0 { return true }
    let error = errno
    if error == EEXIST { return false }
    throw POSIXError(POSIXErrorCode(rawValue: error) ?? .EIO)
}

func downloadMovie(_ value: String?, to destination: URL, recheck: @Sendable () async throws -> Void) async throws -> Bool {
    let url = try movieURL(value)
    let config = URLSessionConfiguration.ephemeral
    config.timeoutIntervalForResource = 1800
    let session = URLSession(configuration: config)
    defer { session.invalidateAndCancel() }
    var request = URLRequest(url: url)
    request.httpMethod = "HEAD"
    let (_, metadata) = try await session.data(for: request, delegate: DirectDownload())
    guard let headers = metadata as? HTTPURLResponse, headers.statusCode == 200,
          let length = headers.value(forHTTPHeaderField: "Content-Length"),
          let bytes = Int(length), bytes > 0 else {
        throw Stop("Could not verify the movie size before downloading.")
    }
    let disk = try destination.deletingLastPathComponent().resourceValues(forKeys: [.volumeAvailableCapacityKey])
    guard let available = disk.volumeAvailableCapacity, available - 1_000_000_000 > bytes else {
        throw Stop("Keeping 1 GB free. Insufficient space for a \(gb(bytes)) download.")
    }
    let (temporary, response) = try await session.download(from: url, delegate: DirectDownload())
    defer { try? FileManager.default.removeItem(at: temporary) }
    guard let http = response as? HTTPURLResponse, http.statusCode == 200,
          http.url == url, http.expectedContentLength > 0,
          let size = try temporary.resourceValues(forKeys: [.fileSizeKey]).fileSize,
          size == bytes, Int64(size) == http.expectedContentLength else {
        throw Stop("Apple did not return a complete movie.")
    }
    // AVFoundation uses the extension when opening a local QuickTime movie.
    // URLSession supplies a .tmp URL. Validate through a private .mov link.
    let movie = temporary.appendingPathExtension("mov")
    guard try install(temporary, at: movie) else { throw Stop("Temporary movie already exists.") }
    defer { try? FileManager.default.removeItem(at: movie) }
    let asset = AVURLAsset(url: movie)
    guard try await !asset.loadTracks(withMediaType: .video).isEmpty,
          try await asset.load(.duration).seconds > 0 else {
        throw Stop("Downloaded data did not contain a playable video track.")
    }
    try await recheck()
    try Task.checkCancellation()
    return try install(temporary, at: destination)
}

struct Plan {
    let window: [String]
    let movies: [String]
    let missing: [String]

    init(shuffle: Shuffle, eligible: Set<String>, opened: Set<String>,
         count: Int, builtIn: Set<String>, cached: Set<String>) throws {
        window = try shuffle.preview(eligible: eligible, open: opened, count: count, builtIn: builtIn)
        movies = window.filter { !builtIn.contains($0) }
        missing = movies.filter { !cached.contains($0) }
    }
}
