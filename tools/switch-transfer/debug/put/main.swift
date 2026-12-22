// Uploads the given files into sdmc:/switch/azkaban-nx (same names replaced) and downloads each
// back into the last argument's folder for a checksum.
import Foundation
var args = Array(CommandLine.arguments.dropFirst())
let backDir = URL(fileURLWithPath: args.removeLast())
func log(_ s: String) { print(s); fflush(stdout) }
do {
    let store = try MTPStore(releasing: true)
    defer { store.close() }
    guard let sd = try store.roots().first(where: { $0.name.contains("SD Card") && !$0.name.contains("install") }),
          let sw = try store.list(sd).first(where: { $0.name.lowercased() == "switch" }),
          let target = try store.list(sw).first(where: { $0.isFolder && $0.name == "azkaban-nx" }) else { log("stop: folders not found"); exit(2) }
    for path in args {
        let file = URL(fileURLWithPath: path)
        try store.uploadItem(file, into: target) { f, d, t in if d == t { log("sent \(f) (\(t) bytes)") } }
        guard let sent = try store.list(target).first(where: { $0.name == file.lastPathComponent }) else { log("stop: \(file.lastPathComponent) missing after upload"); exit(3) }
        try store.download(sent, to: backDir.appendingPathComponent(file.lastPathComponent)) { _, _, _ in }
        log("downloaded back \(sent.name) \(sent.size) bytes")
    }
} catch { log("error: \(error.localizedDescription)"); exit(1) }
