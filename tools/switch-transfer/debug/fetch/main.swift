// Read-only: downloads switch/azkaban-nx/log.txt and the newest Atmosphere crash reports.
import Foundation
let out = URL(fileURLWithPath: CommandLine.arguments[1])
func find(_ store: MTPStore, _ folder: RemoteEntry, _ name: String) throws -> RemoteEntry? {
    try store.list(folder).first { $0.name.lowercased() == name.lowercased() }
}
do {
    let store = try MTPStore(releasing: true)
    defer { store.close() }
    guard let sd = try store.roots().first(where: { $0.name.contains("SD Card") && !$0.name.contains("install") }) else { print("no SD"); exit(1) }
    if let sw = try find(store, sd, "switch"), let game = try find(store, sw, "azkaban-nx") {
        let items = try store.list(game)
        print("azkaban-nx:", items.map { "\($0.name)(\($0.size))" }.joined(separator: ", "))
        for e in items where !e.isFolder && e.name.hasSuffix(".txt") && e.size < 20_000_000 {
            try store.download(e, to: out.appendingPathComponent(e.name)) { _, _, _ in }
        }
        if let cache = items.first(where: { $0.name == "cache" }) {
            print("cache:", try store.list(cache).map { "\($0.name)(\($0.size))" }.joined(separator: ", "))
        }
    }
    if let atm = try find(store, sd, "atmosphere") {
        for sub in ["crash_reports", "fatal_errors", "erpt_reports"] {
            guard let dir = try find(store, atm, sub) else { continue }
            let files = try store.list(dir).filter { !$0.isFolder }.sorted { $0.name > $1.name }
            print(sub + ":", files.prefix(5).map { "\($0.name)(\($0.size))" }.joined(separator: ", "))
            for f in files.prefix(2) where f.size < 5_000_000 {
                try store.download(f, to: out.appendingPathComponent(sub + "-" + f.name)) { _, _, _ in }
            }
        }
    }
} catch { print("error:", error.localizedDescription) }
