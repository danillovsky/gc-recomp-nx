// nx-port: the debugging loop of any port's folder on the card (sdmc:/switch/FOLDER), over MTP
// with DBI's "Run MTP responder".
//   nx-port ls FOLDER                 read-only: the storages with their free space and the folder
//   nx-port put FOLDER BACKDIR FILE…  creates the folder when missing, uploads each file (same
//                                     names replaced) and downloads it back into BACKDIR, for a
//                                     checksum
//   nx-port log FOLDER DIR            read-only: the folder's *.txt (log.txt) and the two newest
//                                     Atmosphere crash reports, into DIR
//   nx-port install NSP               sends one NSP to DBI's "SD Card install" storage, which
//                                     installs it, and lists "Installed games" afterwards
//   nx-port installed TEXT            read-only: the entries of "Installed games" whose name
//                                     contains TEXT (any case)
//   nx-port dir PATH                  read-only: lists PATH, "STORAGE/folder/…" with STORAGE a
//                                     part of a storage's name ("SD Card/switch", "Installed games/X")
//   nx-port get PATH DIR              read-only: downloads the file at PATH into DIR
import Foundation

func log(_ s: String) { print(s); fflush(stdout) }
func stop(_ s: String, _ code: Int32) -> Never { log("stop: " + s); exit(code) }

var args = Array(CommandLine.arguments.dropFirst())
guard args.count >= 2, ["ls", "put", "log", "install", "installed", "dir", "get"].contains(args[0]) else {
    stop("usage: nx-port ls FOLDER | put FOLDER BACKDIR FILE... | log FOLDER DIR | install NSP | installed TEXT | dir PATH | get PATH DIR", 64)
}
let command = args.removeFirst()
let folderName = args.removeFirst()

/// One line of progress per tenth of a large file.
func tenths() -> Progress {
    var last: UInt64 = 0
    return { file, done, total in
        guard total > 0 else { return }
        let step = done * 10 / total
        if step != last || done == total {
            last = step
            if total > 50_000_000 || done == total { log("  \(file): \(done) of \(total) bytes") }
        }
    }
}

do {
    let store = try MTPStore(releasing: true)
    defer { store.close() }
    let roots = try store.roots()
    if command == "dir" || command == "get" {
        var parts = folderName.split(separator: "/").map(String.init)
        let storageName = parts.removeFirst()
        // "SD Card" must not pick "SD Card install".
        guard var at = roots.first(where: { $0.name.hasSuffix(": " + storageName) }) ?? roots.first(where: { $0.name.contains(storageName) })
        else { stop("no storage named \(storageName)", 2) }
        for part in parts {
            guard let next = try store.list(at).first(where: { $0.name == part }) else { stop("\(part) not found", 2) }
            at = next
        }
        if command == "dir" {
            for e in try store.list(at) { log("\(e.name)\(e.isFolder ? "/" : " (\(e.size) bytes)")\(e.modified.isEmpty ? "" : " modified \(e.modified)")") }
        } else {
            guard let dir = args.first, !at.isFolder else { stop("get needs a file's PATH and DIR", 64) }
            let out = URL(fileURLWithPath: dir)
            try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
            try store.download(at, to: out.appendingPathComponent(at.name), progress: tenths())
            log("saved \(at.name) (\(at.size) bytes)")
        }
        exit(0)
    }
    if command == "installed" {
        guard let games = roots.first(where: { $0.name.contains("Installed games") }) else { stop("no Installed games storage", 2) }
        let found = try store.list(games).filter { $0.name.lowercased().contains(folderName.lowercased()) }
        for e in found { log("installed: \(e.name)\(e.isFolder ? "/" : " (\(e.size) bytes)")") }
        log("\(found.count) match(es) for \"\(folderName)\"")
        exit(0)
    }
    if command == "install" {
        // folderName holds the NSP's path here.
        let nsp = URL(fileURLWithPath: folderName)
        guard let target = roots.first(where: { $0.name.contains("SD Card install") }) else { stop("no SD Card install storage", 2) }
        try store.upload(file: nsp, into: target, progress: tenths())
        log("DBI received \(nsp.lastPathComponent)")
        if let games = roots.first(where: { $0.name.contains("Installed games") }) {
            for e in try store.list(games) { log("installed: \(e.name)\(e.isFolder ? "/" : " (\(e.size) bytes)")") }
        }
        exit(0)
    }
    guard let sd = roots.first(where: { $0.name.contains("SD Card") && !$0.name.contains("install") }) else { stop("no SD Card storage", 2) }
    guard let sw = try store.list(sd).first(where: { $0.isFolder && $0.name.lowercased() == "switch" }) else { stop("no switch folder on the card", 2) }
    var target = try store.list(sw).first(where: { $0.isFolder && $0.name == folderName })

    switch command {
    case "ls":
        for r in roots { log("storage \(r.name): \(r.size) bytes free") }
        if let target {
            for e in try store.list(target) { log("\(folderName)/\(e.name)\(e.isFolder ? "/" : " (\(e.size) bytes)")") }
        } else {
            log("\(folderName): not on the card")
        }

    case "put":
        guard args.count >= 2 else { stop("put needs BACKDIR and at least one file", 64) }
        let backDir = URL(fileURLWithPath: args.removeFirst())
        try FileManager.default.createDirectory(at: backDir, withIntermediateDirectories: true)
        if target == nil {
            target = try store.makeFolder(named: folderName, in: sw)
            log("created switch/\(folderName)")
        }
        for path in args {
            let file = URL(fileURLWithPath: path)
            try store.uploadItem(file, into: target!, progress: tenths())
            guard let sent = try store.list(target!).first(where: { !$0.isFolder && $0.name == file.lastPathComponent }) else {
                stop("\(file.lastPathComponent) missing after upload", 3)
            }
            log("sent \(sent.name) (\(sent.size) bytes)")
            try store.download(sent, to: backDir.appendingPathComponent(sent.name), progress: tenths())
            log("downloaded back \(sent.name)")
        }

    case "log":
        guard let dir = args.first else { stop("log needs DIR", 64) }
        let out = URL(fileURLWithPath: dir)
        try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        if let target {
            let items = try store.list(target)
            log("\(folderName): " + items.map { "\($0.name)(\($0.size))" }.joined(separator: ", "))
            for e in items where !e.isFolder && e.name.hasSuffix(".txt") && e.size < 20_000_000 {
                try store.download(e, to: out.appendingPathComponent(e.name)) { _, _, _ in }
                log("saved \(e.name)")
            }
            if let cache = items.first(where: { $0.isFolder && $0.name == "cache" }) {
                log("cache: " + (try store.list(cache).map { "\($0.name)(\($0.size))" }.joined(separator: ", ")))
            }
        } else {
            log("\(folderName): not on the card")
        }
        if let atm = try store.list(sd).first(where: { $0.isFolder && $0.name.lowercased() == "atmosphere" }) {
            let subs = try store.list(atm)
            for sub in ["crash_reports", "fatal_errors", "erpt_reports"] {
                guard let reports = subs.first(where: { $0.name == sub }) else { continue }
                let files = try store.list(reports).filter { !$0.isFolder }.sorted { $0.name > $1.name }
                log(sub + ": " + files.prefix(5).map { "\($0.name)(\($0.size))" }.joined(separator: ", "))
                for f in files.prefix(2) where f.size < 5_000_000 {
                    try store.download(f, to: out.appendingPathComponent(sub + "-" + f.name)) { _, _, _ in }
                }
            }
        }

    default: break
    }
} catch { log("error: \(error.localizedDescription)"); exit(1) }
