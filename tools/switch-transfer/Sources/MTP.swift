// Switch Transfer: MTP over USB (PTP containers on the interface's bulk pipes) with Apple's
// IOUSBHost, for DBI's "MTP responder" and any other MTP device (interface class 6/1/1).
import Foundation
import IOKit
import IOUSBHost

private enum Op: UInt16 {
    case openSession = 0x1002, closeSession = 0x1003, getStorageIDs = 0x1004, getStorageInfo = 0x1005
    case getObjectHandles = 0x1007, getObjectInfo = 0x1008, getObject = 0x1009, deleteObject = 0x100B
    case sendObjectInfo = 0x100C, sendObject = 0x100D, moveObject = 0x1019
    case setObjectPropValue = 0x9804, getObjectPropValue = 0x9803
}
private let responseOK: UInt16 = 0x2001
private let formatFolder: UInt16 = 0x3001, formatUndefined: UInt16 = 0x3000
private let propFileName: UInt16 = 0xDC07, propSize: UInt16 = 0xDC04

/// Little-endian reading and writing of PTP datasets.
private struct Reader {
    let data: Data
    var at = 0
    mutating func u8() -> UInt8 { defer { at += 1 }; return at < data.count ? data[data.startIndex + at] : 0 }
    mutating func u16() -> UInt16 { UInt16(u8()) | UInt16(u8()) << 8 }
    mutating func u32() -> UInt32 { UInt32(u16()) | UInt32(u16()) << 16 }
    mutating func u64() -> UInt64 { UInt64(u32()) | UInt64(u32()) << 32 }
    mutating func string() -> String {
        let count = Int(u8())
        var units: [UInt16] = []
        for _ in 0..<count { units.append(u16()) }
        if units.last == 0 { units.removeLast() }
        return String(decoding: units, as: UTF16.self)
    }
    mutating func array32() -> [UInt32] { (0..<Int(u32())).map { _ in u32() } }
}
private extension Data {
    mutating func put16(_ v: UInt16) { append(UInt8(v & 0xFF)); append(UInt8(v >> 8)) }
    mutating func put32(_ v: UInt32) { put16(UInt16(v & 0xFFFF)); put16(UInt16(v >> 16)) }
    mutating func putString(_ s: String) {
        if s.isEmpty { append(0); return }
        let units = Array(s.utf16.prefix(254))
        append(UInt8(units.count + 1))
        for u in units { put16(u) }
        put16(0)
    }
}

final class MTPStore: RemoteStore {
    let title: String
    private let interface: IOUSBHostInterface
    private let bulkIn: IOUSBHostPipe
    private let bulkOut: IOUSBHostPipe
    private let packet: Int
    private var transaction: UInt32 = 0
    private let chunk = 1 << 20   // 1 MiB transfers, a multiple of every USB packet size

    /// Ends the processes that take MTP devices as soon as they appear: Image Capture's ptpcamerad
    /// (launchd starts it again on demand) and the Android File Transfer agent.
    static func releaseUSB() {
        for name in ["ptpcamerad", "Android File Transfer Agent"] {
            let kill = Process()
            kill.executableURL = URL(fileURLWithPath: "/usr/bin/pkill")
            kill.arguments = ["-9", "-x", name]
            try? kill.run()
            kill.waitUntilExit()
        }
    }

    /// Opens the first MTP interface, seizing it from other clients (Image Capture's ptpcamerad,
    /// Android File Transfer) when they let go; throws a message naming them when they do not.
    /// With `releasing`, ends those clients first and retries for a few seconds while launchd
    /// restarts ptpcamerad, so that this process holds the interface before it does.
    convenience init(releasing: Bool) throws {
        var last: Error = TransferError("")
        for attempt in 0..<(releasing ? 20 : 1) {
            if releasing && attempt % 4 == 0 { MTPStore.releaseUSB() }
            do { try self.init(); return } catch { last = error }
            if releasing { usleep(100_000) }
        }
        throw last
    }

    init() throws {
        let matching = IOUSBHostInterface.__createMatchingDictionary(
            withVendorID: nil, productID: nil, bcdDevice: nil, interfaceNumber: nil, configurationValue: nil,
            interfaceClass: 6, interfaceSubclass: 1, interfaceProtocol: 1, speed: nil, productIDArray: nil).takeRetainedValue()
        let service = IOServiceGetMatchingService(kIOMainPortDefault, matching)
        guard service != 0 else { throw TransferError("Nenhum aparelho MTP no USB. No Switch, abra o DBI em \"Run MTP responder\" e ligue o cabo.") }
        defer { IOObjectRelease(service) }
        var name = [CChar](repeating: 0, count: 128)
        IORegistryEntryGetName(service, &name)
        do {
            interface = try IOUSBHostInterface(__ioService: service, options: .deviceSeize, queue: nil, interestHandler: nil)
        } catch {
            let code = (error as NSError).code
            throw TransferError(String(format: "Outro programa está usando o Switch no USB (Captura de Imagem ou Android File " +
                                "Transfer). Use \"Liberar USB\" e conecte de novo. (0x%08X)", UInt32(truncatingIfNeeded: code)))
        }
        var bulkInAddress = 0, bulkOutAddress = 0, packetSize = 512
        var current: UnsafePointer<IOUSBDescriptorHeader>? = nil
        while let endpoint = IOUSBGetNextEndpointDescriptor(interface.configurationDescriptor, interface.interfaceDescriptor, current) {
            let address = Int(endpoint.pointee.bEndpointAddress)
            if endpoint.pointee.bmAttributes & 3 == 2 {   // bulk
                if address & 0x80 != 0 { bulkInAddress = address } else { bulkOutAddress = address }
                packetSize = Int(UInt16(littleEndian: endpoint.pointee.wMaxPacketSize) & 0x7FF)
            }
            current = UnsafeRawPointer(endpoint).assumingMemoryBound(to: IOUSBDescriptorHeader.self)
        }
        guard bulkInAddress != 0, bulkOutAddress != 0 else { throw TransferError("O aparelho MTP não tem os canais esperados.") }
        bulkIn = try interface.copyPipe(withAddress: bulkInAddress)
        bulkOut = try interface.copyPipe(withAddress: bulkOutAddress)
        packet = max(packetSize, 64)
        title = String(cString: name).replacingOccurrences(of: " MTP", with: "")
        let (code, _) = try transact(.openSession, [1])
        guard code == responseOK || code == 0x201E else { throw TransferError(String(format: "O aparelho recusou a sessão MTP (0x%04X).", code)) }
    }

    func close() {
        _ = try? transact(.closeSession, [])
        interface.destroy()
    }

    // MARK: Transfers

    /// IOUSBHost buffers come from the interface with a fixed length; nil sends a zero-length packet.
    private func io(_ pipe: IOUSBHostPipe, _ data: NSMutableData?, timeout: TimeInterval = 30) throws -> Int {
        var transferred = 0
        try pipe.__sendIORequest(with: data, bytesTransferred: &transferred, completionTimeout: timeout)
        return transferred
    }

    private func buffer(_ capacity: Int) throws -> NSMutableData {
        try interface.ioData(withCapacity: capacity)
    }

    private func header(length: UInt32, type: UInt16, code: UInt16, transaction: UInt32) -> Data {
        var d = Data()
        d.put32(length); d.put16(type); d.put16(code); d.put32(transaction)
        return d
    }

    /// Sends bytes as one bulk transfer, ending with a zero-length packet when the total is a whole
    /// number of packets (PTP over USB marks the end of a phase with a short packet).
    private func sendPhase(_ produce: (inout Data) throws -> Bool) throws {
        var total = 0
        var more = true
        while more {
            var piece = Data()
            more = try produce(&piece)
            if piece.isEmpty { break }
            let out = try buffer(piece.count)
            piece.copyBytes(to: out.mutableBytes.assumingMemoryBound(to: UInt8.self), count: piece.count)
            _ = try io(bulkOut, out)
            total += piece.count
        }
        if total % packet == 0 { _ = try io(bulkOut, nil) }
    }

    /// Reads one container: its header and as many payload bytes as it declares, handing payload
    /// to `consume` in pieces.
    private func receiveContainer(_ consume: (Data) throws -> Void) throws -> (type: UInt16, code: UInt16, params: [UInt32]) {
        var expected = -1, received = 0
        var type: UInt16 = 0, code: UInt16 = 0
        var head = Data()
        repeat {
            let input = try buffer(chunk)
            let n = try io(bulkIn, input, timeout: 60)
            if n == 0 { if expected < 0 { continue } else { break } }
            var bytes = Data(bytes: input.bytes, count: n)
            if expected < 0 {
                var r = Reader(data: bytes)
                let length = r.u32()
                type = r.u16(); code = r.u16(); _ = r.u32()
                expected = length == 0xFFFFFFFF ? Int.max : Int(length)
                head = bytes.prefix(min(bytes.count, 32))
                bytes = bytes.dropFirst(12)
                received = 12
            }
            received += bytes.count
            if type == 2 { try consume(bytes) }
            if expected == Int.max && n < chunk { break }   // >4 GiB data ends with a short transfer
        } while received < expected
        var params: [UInt32] = []
        if type == 3 {
            var r = Reader(data: head); r.at = 12
            while r.at + 4 <= min(head.count, expected) { params.append(r.u32()) }
        }
        return (type, code, params)
    }

    /// One MTP operation: the command, an optional outgoing data phase, then the incoming data
    /// phase (if any) and the response.
    @discardableResult
    /// `send` gets a byte budget for each piece (the first is 12 bytes short, for the header) so that
    /// every transfer but the last is a whole number of packets.
    private func transact(_ op: Op, _ params: [UInt32], send: ((Int, inout Data) throws -> Bool)? = nil, sendLength: UInt64 = 0,
                          receive: ((Data) throws -> Void)? = nil) throws -> (UInt16, [UInt32]) {
        transaction &+= 1
        var command = header(length: UInt32(12 + 4 * params.count), type: 1, code: op.rawValue, transaction: transaction)
        for p in params { command.put32(p) }
        try sendPhase { $0 = command; return false }
        if let send = send {
            let total = 12 + sendLength
            var first = true
            try sendPhase { piece in
                if first {
                    first = false
                    piece = self.header(length: total > 0xFFFFFFFF ? 0xFFFFFFFF : UInt32(total), type: 2, code: op.rawValue,
                                        transaction: self.transaction)
                }
                var body = Data()
                let more = try send(piece.isEmpty ? self.chunk : self.chunk - 12, &body)
                piece.append(body)
                return more
            }
        }
        while true {
            let reply = try receiveContainer { data in try receive?(data) }
            if reply.type == 3 { return (reply.code, reply.params) }
        }
    }

    private func check(_ result: (UInt16, [UInt32]), _ what: String) throws -> [UInt32] {
        guard result.0 == responseOK else { throw TransferError(String(format: "%@: o aparelho respondeu 0x%04X.", what, result.0)) }
        return result.1
    }

    private func data(_ op: Op, _ params: [UInt32], _ what: String) throws -> Data {
        var collected = Data()
        _ = try check(transact(op, params, receive: { collected.append($0) }), what)
        return collected
    }

    // MARK: RemoteStore

    func roots() throws -> [RemoteEntry] {
        var r = Reader(data: try data(.getStorageIDs, [], "Lista de armazenamentos"))
        return try r.array32().map { id in
            var info = Reader(data: try data(.getStorageInfo, [id], "Armazenamento"))
            _ = info.u16(); _ = info.u16(); _ = info.u16()
            let capacity = info.u64(), free = info.u64()
            _ = info.u32()
            let description = info.string(), label = info.string()
            let name = !description.isEmpty ? description : (!label.isEmpty ? label : String(format: "Armazenamento %08X", id))
            _ = capacity
            return RemoteEntry(name: name, isFolder: true, size: free, storage: id, handle: 0xFFFFFFFF)
        }
    }

    func list(_ folder: RemoteEntry) throws -> [RemoteEntry] {
        var r = Reader(data: try data(.getObjectHandles, [folder.storage, 0, folder.handle], "Lista da pasta"))
        return try r.array32().map { try entry(handle: $0) }
            .sorted { ($0.isFolder ? 0 : 1, $0.name.lowercased()) < ($1.isFolder ? 0 : 1, $1.name.lowercased()) }
    }

    private func entry(handle: UInt32) throws -> RemoteEntry {
        var r = Reader(data: try data(.getObjectInfo, [handle], "Informações do arquivo"))
        let storage = r.u32(), format = r.u16()
        _ = r.u16()
        var size = UInt64(r.u32())
        r.at += 2 + 4 * 6 + 4   // thumbnail and image fields, parent
        _ = r.u16(); _ = r.u32(); _ = r.u32()
        let name = r.string()
        _ = r.string()                 // capture date
        let modified = r.string()      // "YYYYMMDDThhmmss", when the device gives one
        if size == 0xFFFFFFFF, let value = try? data(.getObjectPropValue, [handle, UInt32(propSize)], "Tamanho") {
            var big = Reader(data: value); size = big.u64()
        }
        return RemoteEntry(name: name, isFolder: format == formatFolder, size: size, storage: storage, handle: handle, modified: modified)
    }

    private func sendInfo(name: String, size: UInt64, folder: Bool, into parent: RemoteEntry) throws -> UInt32 {
        var info = Data()
        info.put32(parent.storage)
        info.put16(folder ? formatFolder : formatUndefined)
        info.put16(0)
        info.put32(size > 0xFFFFFFFE ? 0xFFFFFFFF : UInt32(size))
        info.put16(0); info.put32(0); info.put32(0); info.put32(0)   // thumbnail
        info.put32(0); info.put32(0); info.put32(0)                  // image
        info.put32(parent.handle == 0xFFFFFFFF ? 0 : parent.handle)
        info.put16(folder ? 1 : 0); info.put32(0); info.put32(0)      // association, sequence
        info.putString(name); info.putString(""); info.putString(""); info.putString("")
        let payload = info
        let params = try check(transact(.sendObjectInfo, [parent.storage, parent.handle], send: { _, piece in piece = payload; return false },
                                        sendLength: UInt64(payload.count)), "Criar \(name)")
        return params.count > 2 ? params[2] : 0
    }

    func makeFolder(named name: String, in folder: RemoteEntry) throws -> RemoteEntry {
        let handle = try sendInfo(name: name, size: 0, folder: true, into: folder)
        return RemoteEntry(name: name, isFolder: true, size: 0, storage: folder.storage, handle: handle)
    }

    func upload(file: URL, into folder: RemoteEntry, progress: @escaping Progress) throws {
        let size = UInt64((try FileManager.default.attributesOfItem(atPath: file.path)[.size] as? NSNumber)?.uint64Value ?? 0)
        let name = file.lastPathComponent
        _ = try sendInfo(name: name, size: size, folder: false, into: folder)
        guard let handle = FileHandle(forReadingAtPath: file.path) else { throw TransferError("Não foi possível ler \(name).") }
        defer { try? handle.close() }
        var sent: UInt64 = 0
        progress(name, 0, size)
        _ = try check(transact(.sendObject, [], send: { budget, piece in
            let data = handle.readData(ofLength: budget)
            piece = data
            sent += UInt64(data.count)
            progress(name, sent, size)
            return sent < size && !data.isEmpty
        }, sendLength: size), "Enviar \(name)")
    }

    func download(_ entry: RemoteEntry, to file: URL, progress: @escaping Progress) throws {
        FileManager.default.createFile(atPath: file.path, contents: nil)
        guard let out = FileHandle(forWritingAtPath: file.path) else { throw TransferError("Não foi possível gravar \(file.lastPathComponent).") }
        defer { try? out.close() }
        var got: UInt64 = 0
        progress(entry.name, 0, entry.size)
        _ = try check(transact(.getObject, [entry.handle], receive: { data in
            out.write(data)
            got += UInt64(data.count)
            progress(entry.name, got, entry.size)
        }), "Baixar \(entry.name)")
    }

    func delete(_ entry: RemoteEntry) throws {
        _ = try check(transact(.deleteObject, [entry.handle, 0]), "Apagar \(entry.name)")
    }

    /// Moves a file or folder into another folder of the same device (no data is copied).
    func move(_ entry: RemoteEntry, into folder: RemoteEntry) throws {
        _ = try check(transact(.moveObject, [entry.handle, folder.storage, folder.handle == 0xFFFFFFFF ? 0 : folder.handle]),
                      "Mover \(entry.name)")
    }

    func rename(_ entry: RemoteEntry, to name: String) throws {
        var value = Data(); value.putString(name)
        let payload = value
        _ = try check(transact(.setObjectPropValue, [entry.handle, UInt32(propFileName)], send: { _, piece in piece = payload; return false },
                               sendLength: UInt64(payload.count)), "Renomear \(entry.name)")
    }
}

// The app uses one store from a serial queue at a time.
extension MTPStore: @unchecked Sendable {}
