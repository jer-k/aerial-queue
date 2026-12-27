import Foundation

let usage = """
Usage: aerial-queue --count N [--download]
       aerial-queue --self-test

Preview N downloadable Aerials starting with the current one. Already cached
movies count toward N. Built-in movies are shown but take no download slot.
Set AERIAL_COUNT to change the default of 14. --count takes precedence.
--download fetches only missing movies in that window, without removing extras.
"""

struct Options {
    let count: Int
    let download: Bool

    init(_ args: [String], environment: [String: String] = ProcessInfo.processInfo.environment) throws {
        var it = args.makeIterator()
        var value: String?
        var fetch = false
        while let flag = it.next() {
            switch flag {
            case "--count" where value == nil:
                guard let n = it.next() else { throw Stop("Supply a number after --count.") }
                value = n
            case "--download" where !fetch: fetch = true
            default: throw Stop("Unknown or duplicate argument \(flag).\n\(usage)")
            }
        }
        guard let n = Int(value ?? environment["AERIAL_COUNT"] ?? "14"), n > 0 else {
            throw Stop("Use a positive integer for the download count.")
        }
        count = n
        download = fetch
    }
}

func testPreview() throws {
    let ids = (0..<20).map(String.init)
    let all = Set(ids)
    var passed = 0
    func check(_ predicate: @autoclosure () throws -> Bool) throws {
        guard try predicate() else { throw Stop("Self-test \(passed + 1) failed.") }
        passed += 1
    }
    func reject<T>(_ run: () throws -> T) throws {
        do { _ = try run() } catch is Stop { passed += 1; return }
        throw Stop("Self-test \(passed + 1) unexpectedly accepted input.")
    }
    func preview(_ id: String, _ open: Set<String>, _ order: [String], _ n: Int = 14) throws -> [String] {
        try Shuffle(current: id, order: order, changed: Date()).preview(eligible: all, open: open, count: n)
    }
    try check(preview("6", ["6"], ids) == Array(ids[6...]))
    try check(preview("19", ["19"], ids) == ["19"])
    try check(preview("0", ["0"], ids, 1) == ["0"])
    try check(preview("0", ["0"], ids, 20) == ids)
    for (id, open, order) in [("1", [], ids), ("1", ["2"], ids), ("1", ["1", "2"], ids),
                              ("1", ["1"], ids + ["1"]), ("x", ["x"], ids)] {
        try reject { try preview(id, Set(open), order) }
    }
    for n in [0, -1, 21, Int.max] { try reject { try preview("1", ["1"], ids, n) } }
    let plan = try Plan(shuffle: Shuffle(current: "1", order: ids, changed: Date()),
                        eligible: all, opened: ["1"], count: 3, builtIn: ["2"], cached: ["1","4","5"])
    try check(plan.window == ["1","2","3","4"])
    try check(plan.movies == ["1","3","4"])
    try check(plan.missing == ["3"])
    // Starting the built-in movie should advance the download window by one.
    let advanced = try Plan(shuffle: Shuffle(current: "2", order: ids, changed: Date()),
                            eligible: all, opened: ["2"], count: 3, builtIn: ["2"], cached: Set(plan.movies))
    try check(advanced.window == ["2","3","4","5"])
    try check(advanced.missing == ["5"])
    let final = try Plan(shuffle: Shuffle(current: "19", order: ids, changed: Date()),
                         eligible: all, opened: ["19"], count: 3, builtIn: ["19"], cached: [])
    try check(final.window == ["19"] && final.missing.isEmpty)
    try check(Options([], environment: [:]).count == 14)
    try check(Options([], environment: ["AERIAL_COUNT":"4"]).count == 4)
    try check(Options(["--count","7"], environment: ["AERIAL_COUNT":"4"]).count == 7)
    try check(!Options(["--count","2"]).download)
    try check(Options(["--download","--count","2"]).download)
    for args in [["--count"], ["--count","0"], ["--count","-1"], ["--count","1.5"],
                 ["--count","3","--count","4"], ["--download","--download"], ["--delete"]] {
        try reject { try Options(args) }
    }
    for url in ["http://sylvan.apple.com/itunes-assets/x.mov", "https://example.com/itunes-assets/x.mov",
                "https://sylvan.apple.com.evil.invalid/itunes-assets/x.mov","file:///tmp/x.mov"] {
        try reject { try movieURL(url) }
    }
    let fm = FileManager.default
    let dir = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try fm.createDirectory(at: dir, withIntermediateDirectories: false)
    defer { try? fm.removeItem(at: dir) }
    let src = dir.appendingPathComponent("input")
    let dst = dir.appendingPathComponent("output")
    try Data([1]).write(to: src)
    try check(install(src, at: dst))
    try check(Data(contentsOf: dst) == Data([1]))
    let other = dir.appendingPathComponent("other")
    try Data([2]).write(to: other)
    try check(!install(other, at: dst))
    try check(Data(contentsOf: dst) == Data([1]))
    print("\(passed) checks passed.")
}

func runCommand(_ args: [String]) async throws {
    switch args {
    case ["--self-test"]: try testPreview()
    case ["--help"], ["-h"]: print(usage)
    default:
        let options = try Options(args)
        let cache = VideoCache()
        var state = try await cache.read(options.count)
        if options.download {
            state = try await cache.fill(state) { print($0) }
        }
        print("Shuffle All • \(state.frequency) • \(state.files.count) cached • \(gb(state.total))")
        for (i, id) in state.plan.window.enumerated() {
            let status = state.builtIn.contains(id) ? "built in" : state.files[id].map { gb($0.bytes) } ?? "missing"
            print("\(i == 0 ? "Now" : state.count == state.maximum ? "–" : "+\(i)")  \(state.label(id))  \(status)")
        }
        print("\(state.plan.movies.count) of \(state.count) selected • \(state.plan.missing.count) missing • \(gb(state.selected)) inside • \(gb(state.outside)) outside")
        if state.plan.movies.count < state.count { print("Waiting for the next shuffle. Cleanup paused.") }
    }
}
