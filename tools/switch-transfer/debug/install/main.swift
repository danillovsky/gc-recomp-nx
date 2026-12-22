// Approved: sends one NSP to DBI's "SD Card install" storage, which installs it.
import Foundation
let nsp = URL(fileURLWithPath: CommandLine.arguments[1])
do {
    let store = try MTPStore(releasing: true)
    defer { store.close() }
    guard let target = try store.roots().first(where: { $0.name.contains("SD Card install") }) else { print("no SD Card install storage"); exit(2) }
    try store.upload(file: nsp, into: target) { f, d, t in if d == t { print("sent \(f) (\(t) bytes)") } }
    print("DBI received it")
} catch { print("error: \(error.localizedDescription)") }
