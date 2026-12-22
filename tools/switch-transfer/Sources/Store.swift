// Switch Transfer: the model of the console's storage as the app sees it over MTP.
import Foundation

/// A file or folder on the console, or one of its storages (MTP) at the top level.
struct RemoteEntry: Identifiable, Hashable {
    var name: String
    var isFolder: Bool
    var size: UInt64
    /// Unused over MTP (kept for other connections).
    var path: String = ""
    /// MTP: the storage and object handle (0xFFFFFFFF is a storage's root).
    var storage: UInt32 = 0
    var handle: UInt32 = 0
    /// MTP: the modification date as the device writes it ("YYYYMMDDThhmmss"), or empty.
    var modified: String = ""
    var id: String { path.isEmpty ? "\(storage):\(handle)" : path }
}

struct TransferError: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}

/// Progress of one transfer: bytes of the current file, and its name.
typealias Progress = (_ file: String, _ done: UInt64, _ total: UInt64) -> Void

/// One connection to the console's storage. Calls block; the app runs them off the main thread.
protocol RemoteStore: AnyObject {
    var title: String { get }
    /// The top level: the device's storages.
    func roots() throws -> [RemoteEntry]
    func list(_ folder: RemoteEntry) throws -> [RemoteEntry]
    func upload(file: URL, into folder: RemoteEntry, progress: @escaping Progress) throws
    func makeFolder(named name: String, in folder: RemoteEntry) throws -> RemoteEntry
    func download(_ entry: RemoteEntry, to file: URL, progress: @escaping Progress) throws
    func delete(_ entry: RemoteEntry) throws
    func rename(_ entry: RemoteEntry, to name: String) throws
    func close()
}

extension RemoteStore {
    /// Sends a file, or a folder with everything in it (folders that exist are reused, files of the
    /// same name replaced).
    func uploadItem(_ url: URL, into folder: RemoteEntry, progress: @escaping Progress) throws {
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory) else { return }
        let name = url.lastPathComponent
        let siblings = try list(folder)
        if !isDirectory.boolValue {
            // A file of the same name is replaced (the app asks first).
            if let old = siblings.first(where: { !$0.isFolder && $0.name == name }) { try delete(old) }
            try upload(file: url, into: folder, progress: progress)
            return
        }
        let existing = siblings.first { $0.isFolder && $0.name == name }
        let target = try existing ?? makeFolder(named: name, in: folder)
        let children = try FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: nil)
        for child in children.sorted(by: { $0.lastPathComponent < $1.lastPathComponent })
        where !child.lastPathComponent.hasPrefix(".") {
            try uploadItem(child, into: target, progress: progress)
        }
    }

    /// Receives a file, or a folder with everything in it, into a local folder.
    func downloadItem(_ entry: RemoteEntry, into folder: URL, progress: @escaping Progress) throws {
        let target = folder.appendingPathComponent(entry.name)
        if !entry.isFolder {
            try download(entry, to: target, progress: progress)
            return
        }
        try FileManager.default.createDirectory(at: target, withIntermediateDirectories: true)
        for child in try list(entry) { try downloadItem(child, into: target, progress: progress) }
    }

    /// Deletes a folder's contents before the folder itself.
    func deleteItem(_ entry: RemoteEntry) throws {
        if entry.isFolder { for child in try list(entry) { try deleteItem(child) } }
        try delete(entry)
    }
}
