import Foundation

@main
struct Entry {
    @MainActor static func main() async {
        let args = Array(CommandLine.arguments.dropFirst()).filter { !$0.hasPrefix("-psn_") }
        if args.isEmpty {
            AerialQueueApp.main()
            return
        }
        do { try await runCommand(args) }
        catch {
            FileHandle.standardError.write(Data("Stopped: \(error)\n".utf8))
            exit(1)
        }
    }
}
