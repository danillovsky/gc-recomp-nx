// Read-only: downloads switch/azkaban-nx/log.txt, the game's saves folder (into saves/), the
// newest screenshots of the console's Album (into album/) and the newest Atmosphere crash reports.
import Foundation
let out = URL(fileURLWithPath: CommandLine.arguments[1])
func find(_ store: MTPStore, _ folder: RemoteEntry, _ name: String) throws -> RemoteEntry? {
    try store.list(folder).first { $0.name.lowercased() == name.lowercased() }
}
func pull(_ store: MTPStore, _ folder: RemoteEntry, to: URL) throws {
    try FileManager.default.createDirectory(at: to, withIntermediateDirectories: true)
    for e in try store.list(folder) {
        let target = to.appendingPathComponent(e.name)
        if e.isFolder { try pull(store, e, to: target) }
        else if e.size < 20_000_000 {
            try store.download(e, to: target) { _, _, _ in }
            print("saved", target.path, "(\(e.size))")
        }
    }
}
// Every picture under a folder, as (path, entry); Album folders are year/month/day.
func pictures(_ store: MTPStore, _ folder: RemoteEntry, _ path: String) throws -> [(String, RemoteEntry)] {
    var found: [(String, RemoteEntry)] = []
    for e in try store.list(folder) {
        if e.isFolder { found += try pictures(store, e, path + "/" + e.name) }
        else if e.name.lowercased().hasSuffix(".jpg") || e.name.lowercased().hasSuffix(".png") { found.append((path + "/" + e.name, e)) }
    }
    return found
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
        if let saves = items.first(where: { $0.name == "saves" && $0.isFolder }) {
            try pull(store, saves, to: out.appendingPathComponent("saves"))
        }
        if let cache = items.first(where: { $0.name == "cache" }) {
            print("cache:", try store.list(cache).map { "\($0.name)(\($0.size))" }.joined(separator: ", "))
        }
    }
    if let nintendo = try find(store, sd, "Nintendo"), let album = try find(store, nintendo, "Album") {
        let newest = try pictures(store, album, "").sorted { $0.0 > $1.0 }.prefix(12)
        print("album:", newest.map { "\($0.0)(\($0.1.size))" }.joined(separator: ", "))
        let to = out.appendingPathComponent("album")
        try FileManager.default.createDirectory(at: to, withIntermediateDirectories: true)
        for (_, e) in newest where e.size < 5_000_000 { try store.download(e, to: to.appendingPathComponent(e.name)) { _, _, _ in } }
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
