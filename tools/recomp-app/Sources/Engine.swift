// What the app does, without its window: reads a disc, translates its code, assembles the
// Switch's card folder and starts the game on the Mac. Everything runs the programs and files
// inside the app's own bundle (Contents/Resources: bin/, lib/ and ports/), so the app needs
// no toolchain installed.
import Foundation

/// One runner the bundle carries.
struct Port: Equatable {
    let key: String          // its folder in Resources/ports
    let discID: String?      // the game it was made for; nil is the generic runner
    let revision: Int?       // the disc revision it was checked on
    let name: String         // the runner's name, as its log shows it
    let menuTitle: String    // what the Homebrew Menu lists the NRO as
    let target: String       // the Mac executable's and the NRO's name
    let config: String?      // translation configuration the port ships
    let configEnv: String    // how the Mac runner is told where that file is
    let author: String       // the NSP's publisher
    let version: String      // the NSP's version
    let titleID: String?     // the NSP forwarder's; nil: made from the disc's ID

    var isGeneric: Bool { discID == nil }
    /// On the card everything of a game lives in sdmc:/switch/<this>/.
    func switchFolder(for id: String) -> String { isGeneric ? "gcnx-" + id.lowercased() : target }

    static let known = [
        Port(key: "gaze69", discID: "GAZE69", revision: 0, name: "Azkaban NX", menuTitle: "Harry Potter and the Prisoner of Azkaban", target: "azkaban-nx",
             config: "gaze69.cfg", configEnv: "GAZE69_CONFIG", author: "Azkaban NX", version: "0.1.0", titleID: "01005a0e69a00000"),
        Port(key: "ghse69", discID: "GHSE69", revision: 0, name: "Chamber NX", menuTitle: "Harry Potter and the Chamber of Secrets", target: "chamber-nx",
             config: "ghse69.cfg", configEnv: "GCNX_CONFIG", author: "Chamber NX", version: "0.3.0", titleID: "01005a0e69b00000"),
    ]
    static let generic = Port(key: "generic", discID: nil, revision: nil, name: "GC NX", menuTitle: "GC NX", target: "gc-nx",
                              config: nil, configEnv: "GCNX_CONFIG", author: "GC NX", version: "0.1.0", titleID: nil)

    /// GCNX_GENERIC in the environment gives every disc the generic runner (to test it with a
    /// disc that has a port).
    static func matching(_ id: String) -> Port {
        if ProcessInfo.processInfo.environment["GCNX_GENERIC"] != nil { return generic }
        return known.first { $0.discID == id } ?? generic
    }
}

struct DiscInfo: Equatable {
    var id = ""
    var revision = 0
    var name = ""
    var executableBytes = 0
    var modules = 0
}

struct TranslationStats: Equatable {
    var functions = 0
    var codeBytes = 0
    var fileBytes = 0
    var seconds = 0.0
    var host = ""            // "switch" or "mac": which runner takes the image
    /// The automatic analysis (generic runner): functions the discovery left out and the
    /// registers found to hold globals ("r14", "none"; empty when the analysis did not run).
    var recovered = 0
    var sharedRegisters = ""
    /// Functions written in assembly outside the calling convention, translated exactly.
    var handWritten = 0
}

struct EngineError: LocalizedError {
    let message: String
    var errorDescription: String? { message }
}

final class Engine {
    let resources: URL
    let library: URL         // saves, caches and settings of each game, by disc ID

    init() {
        resources = Bundle.main.resourceURL ?? URL(fileURLWithPath: CommandLine.arguments[0]).deletingLastPathComponent()
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        library = support.appendingPathComponent("GC Recomp NX", isDirectory: true)
    }

    var translator: URL { resources.appendingPathComponent("bin/gcnx-translate") }
    func portFolder(_ port: Port) -> URL { resources.appendingPathComponent("ports/\(port.key)", isDirectory: true) }

    /// What the bundle lacks for this port, if anything (a build without the Switch tools has no NROs).
    func missing(_ port: Port) -> (mac: Bool, nro: Bool) {
        let fm = FileManager.default
        return (!fm.isExecutableFile(atPath: resources.appendingPathComponent("bin/\(port.target)").path),
                !fm.fileExists(atPath: portFolder(port).appendingPathComponent("switch/\(port.target).nro").path))
    }

    func gameFolder(_ id: String) throws -> URL {
        let folder = library.appendingPathComponent(id, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    /// The translation configuration a game is translated with: the port's own, or for the
    /// generic runner a game.cfg the player put in the game's folder.
    func config(_ port: Port, id: String) throws -> URL? {
        if let name = port.config { return portFolder(port).appendingPathComponent(name) }
        let own = try gameFolder(id).appendingPathComponent("game.cfg")
        return FileManager.default.fileExists(atPath: own.path) ? own : nil
    }

    /// Exact translation: every function writes all guest registers back at calls and returns.
    /// Much larger and slower code. The translator's analysis finds the registers a game keeps
    /// globals in by itself (GH4E69's r14), so this is a last resort for a game that still stops
    /// at its start. Only the generic runner's games have the choice; it is kept in the game's
    /// folder ("translation.txt").
    func exact(_ port: Port, id: String) -> Bool {
        guard port.isGeneric else { return false }
        if let folder = try? gameFolder(id),
           let saved = try? String(contentsOf: folder.appendingPathComponent("translation.txt"), encoding: .utf8) {
            return saved.hasPrefix("exact")
        }
        return false
    }

    /// What the Mac runner learned while the game ran: functions the game called that the
    /// translation lacked (cache/learned.cfg in the game's folder). The card folder takes it along.
    func learned(_ id: String) -> URL? {
        guard let file = try? gameFolder(id).appendingPathComponent("cache/learned.cfg"),
              FileManager.default.fileExists(atPath: file.path) else { return nil }
        return file
    }

    func setExact(_ on: Bool, id: String) throws {
        try (on ? "exact\n" : "standard\n").write(to: gameFolder(id).appendingPathComponent("translation.txt"),
                                                   atomically: true, encoding: .utf8)
    }

    /// A game.cfg this app wrote for a disc in an earlier version (the functions the discovery
    /// leaves out, which the translator's analysis now finds by itself) is taken away; one the
    /// player wrote stays. Returns whether a file was removed.
    func retireGeneratedConfig(_ info: DiscInfo, port: Port) -> Bool {
        guard port.isGeneric, let file = try? gameFolder(info.id).appendingPathComponent("game.cfg"),
              let text = try? String(contentsOf: file, encoding: .utf8),
              text.contains("found by GC Recomp NX") else { return false }
        return (try? FileManager.default.removeItem(at: file)) != nil
    }

    /// What the translator's analysis finds in a disc, without translating: the functions the
    /// discovery leaves out, the registers that hold globals, and the functions written in
    /// assembly outside the calling convention (translated exactly, one by one).
    func analysis(_ disc: URL) throws -> (functions: Int, shared: [String], handWritten: Int) {
        var functions = 0
        var handWritten = 0
        var shared: [String] = []
        _ = try run(translator, ["analyze", disc.path]) { line in
            let words = line.split(separator: " ").map(String.init)
            if words.first == "function" { functions += 1 }
            if words.first == "exact" { handWritten += 1 }
            if words.first == "register", words.last == "shared", words.count > 1 { shared.append(words[1]) }
        }
        return (functions, shared, handWritten)
    }

    /// The Mac runner translates a disc itself, with the analysis and without the exact mode: a
    /// game set to the exact mode gets its image made here first, which the runner then finds valid.
    func prepareMacCache(_ disc: URL, info: DiscInfo, port: Port) throws {
        guard exact(port, id: info.id) else { return }
        let cache = try gameFolder(info.id).appendingPathComponent("cache", isDirectory: true)
        _ = try translate(disc, config: try config(port, id: info.id), cache: cache, forSwitch: false, exact: true,
                          auto: port.isGeneric, learned: port.isGeneric ? cache.appendingPathComponent("learned.cfg") : nil) { _ in }
    }

    // MARK: Programs

    /// Runs a program of the bundle to its end; `line` gets each line of its output.
    @discardableResult
    func run(_ program: URL, _ arguments: [String], environment: [String: String] = [:], directory: URL? = nil,
             line: (String) -> Void) throws -> Int32 {
        let process = Process()
        process.executableURL = program
        if let directory { process.currentDirectoryURL = directory }
        process.arguments = arguments
        process.environment = ProcessInfo.processInfo.environment.merging(environment) { _, new in new }
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        do { try process.run() } catch { throw EngineError(message: "Não consegui iniciar \(program.lastPathComponent): \(error.localizedDescription)") }
        var pending = Data()
        while true {
            let chunk = pipe.fileHandleForReading.availableData
            if chunk.isEmpty { break }
            pending.append(chunk)
            while let newline = pending.firstIndex(where: { $0 == 0x0a || $0 == 0x0d }) {
                let text = String(decoding: pending[pending.startIndex..<newline], as: UTF8.self)
                pending.removeSubrange(pending.startIndex...newline)
                if !text.isEmpty { line(text) }
            }
        }
        if !pending.isEmpty { line(String(decoding: pending, as: UTF8.self)) }
        process.waitUntilExit()
        return process.terminationStatus
    }

    // MARK: Compressed files

    static let discExtensions: Set<String> = ["iso", "gcm", "rvz"]
    static let archiveExtensions: Set<String> = ["zip", "7z"]

    /// Where disc images taken out of compressed files are kept, one folder per file.
    var unpackedFolder: URL { library.appendingPathComponent("Discos", isDirectory: true) }

    /// The disc image a file stands for: the file itself, or the image inside a compressed file
    /// (.zip or .7z, told apart by content, not by name), which is taken out once into the
    /// app's folder and found there the next time. `progress` gets the unpacked fraction.
    func disc(from file: URL, progress: @escaping (Double) -> Void = { _ in }) throws -> URL {
        guard Engine.archiveExtensions.contains(file.pathExtension.lowercased()) else { return file }
        let fm = FileManager.default
        let tar = URL(fileURLWithPath: "/usr/bin/tar")   // libarchive: reads zip and 7z alike
        // Names and sizes come from two listings in the same order, so that a name with spaces
        // never has to be cut out of a listing line.
        var names: [String] = [], details: [String] = [], said: [String] = []
        guard try run(tar, ["-tf", file.path], line: { names.append($0) }) == 0 else {
            throw EngineError(message: "Não consegui abrir \(file.lastPathComponent) como .zip ou .7z"
                              + (names.last.map { ": \($0)" } ?? "."))
        }
        try run(tar, ["-tvf", file.path]) { details.append($0) }
        var best: (name: String, size: Int)?
        for (index, name) in names.enumerated() {
            let leaf = (name as NSString).lastPathComponent
            guard Engine.discExtensions.contains((leaf as NSString).pathExtension.lowercased()),
                  !leaf.hasPrefix("._"), !name.hasPrefix("__MACOSX/"), !name.hasPrefix("-") else { continue }
            let fields = index < details.count ? details[index].split(separator: " ", omittingEmptySubsequences: true) : []
            let size = fields.count > 4 ? Int(fields[4]) ?? 0 : 0
            if best == nil || size > best!.size { best = (name, size) }
        }
        guard let entry = best else {
            throw EngineError(message: "\(file.lastPathComponent) não tem uma imagem de disco (.iso, .gcm ou .rvz) dentro.")
        }
        let attributes = try fm.attributesOfItem(atPath: file.path)
        let stamp = "\(file.path)\n\(attributes[.size] ?? 0)\n\((attributes[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0)\n\(entry.name)\n\(entry.size)\n"
        let folder = unpackedFolder.appendingPathComponent(file.deletingPathExtension().lastPathComponent, isDirectory: true)
        let image = folder.appendingPathComponent((entry.name as NSString).lastPathComponent)
        let origin = folder.appendingPathComponent("origem.txt")
        if let saved = try? String(contentsOf: origin, encoding: .utf8), saved == stamp,
           let size = try? fm.attributesOfItem(atPath: image.path)[.size] as? Int, size == entry.size, size > 0 {
            return image
        }
        try? fm.removeItem(at: folder)
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        if let free = try? folder.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]).volumeAvailableCapacityForImportantUsage,
           free < Int64(entry.size) + 512 * 1024 * 1024 {
            throw EngineError(message: "Falta espaço no Mac para descompactar a imagem (\(ByteCountFormatter.string(fromByteCount: Int64(entry.size), countStyle: .file))).")
        }
        // The image goes out through the standard output into a file this app names: nothing
        // in the compressed file chooses where it is written. The name is a pattern to tar, so
        // its special characters are escaped.
        let part = folder.appendingPathComponent("imagem.part")
        fm.createFile(atPath: part.path, contents: nil)
        let pattern = entry.name.reduce(into: "") { text, character in
            if "\\*?[]".contains(character) { text.append("\\") }
            text.append(character)
        }
        let process = Process()
        process.executableURL = tar
        process.arguments = ["-xOf", file.path, pattern]
        process.standardOutput = try FileHandle(forWritingTo: part)
        let errors = Pipe()
        process.standardError = errors
        try process.run()
        // A reader for the errors, so that a long message never fills the pipe and stalls tar.
        let reader = DispatchQueue(label: "gc-recomp-nx.unpack")
        reader.async {
            let text = String(decoding: errors.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            said = text.split(separator: "\n").map(String.init)
        }
        while process.isRunning {
            Thread.sleep(forTimeInterval: 0.2)
            if entry.size > 0, let size = try? fm.attributesOfItem(atPath: part.path)[.size] as? Int {
                progress(min(1, Double(size) / Double(entry.size)))
            }
        }
        reader.sync {}
        let written = (try? fm.attributesOfItem(atPath: part.path)[.size] as? Int) ?? 0
        guard process.terminationStatus == 0, written > 0, entry.size == 0 || written == entry.size else {
            try? fm.removeItem(at: folder)
            throw EngineError(message: "Não consegui descompactar \(file.lastPathComponent)" + (said.last.map { ": \($0)" } ?? "."))
        }
        try fm.moveItem(at: part, to: image)
        try stamp.replacingOccurrences(of: "\n\(entry.size)\n", with: "\n\(written)\n").write(to: origin, atomically: true, encoding: .utf8)
        return image
    }

    func info(_ disc: URL) throws -> DiscInfo {
        var info = DiscInfo()
        var failure = ""
        let status = try run(translator, ["info", disc.path]) { line in
            let parts = line.split(separator: " ", maxSplits: 1).map(String.init)
            let value = parts.count > 1 ? parts[1] : ""
            switch parts.first {
            case "id": info.id = value
            case "revision": info.revision = Int(value) ?? 0
            case "name": info.name = value.trimmingCharacters(in: .whitespaces)
            case "dol_bytes": info.executableBytes = Int(value) ?? 0
            case "modules": info.modules = Int(value) ?? 0
            case "error": failure = value
            default: break
            }
        }
        if status != 0 || info.id.count != 6 {
            throw EngineError(message: "Não li um jogo de GameCube nesse arquivo" + (failure.isEmpty ? "." : ": \(failure)."))
        }
        return info
    }

    /// Translates the disc's code into `cache`/<ID>.gcbe, for the Switch's runner or the Mac's.
    /// `auto`: the generic runner's translation, with the translator's analysis (the runner
    /// expects it). `learned`: the file of functions learned at run time that belongs to this
    /// cache (it may not exist).
    func translate(_ disc: URL, config: URL?, cache: URL, forSwitch: Bool, exact: Bool, auto: Bool, learned: URL? = nil,
                   progress: (Double) -> Void) throws -> TranslationStats {
        try FileManager.default.createDirectory(at: cache, withIntermediateDirectories: true)
        var arguments = ["translate", disc.path, cache.path]
        if let config { arguments += ["--config", config.path] }
        if let learned { arguments += ["--learned", learned.path] }
        if forSwitch { arguments.append("--switch") }
        if exact { arguments.append("--exact") }
        if auto { arguments.append("--auto") }
        var stats = TranslationStats()
        var failure = ""
        var finished = false
        let status = try run(translator, arguments) { line in
            let words = line.split(separator: " ").map(String.init)
            switch words.first {
            case "progress":
                progress((Double(words.count > 1 ? words[1] : "") ?? 0) / 100)
            case "analysis":   // "analysis functions N shared r14,r15 exact N" or "... shared none ..."
                if words.count > 4 {
                    stats.recovered = Int(words[2]) ?? 0
                    stats.sharedRegisters = words[4]
                }
                if words.count > 6 { stats.handWritten = Int(words[6]) ?? 0 }
            case "done":
                finished = true
                var n = 1
                while n + 1 < words.count {
                    let value = words[n + 1]
                    switch words[n] {
                    case "functions": stats.functions = Int(value) ?? 0
                    case "code_bytes": stats.codeBytes = Int(value) ?? 0
                    case "file_bytes": stats.fileBytes = Int(value) ?? 0
                    case "seconds": stats.seconds = Double(value) ?? 0
                    case "host": stats.host = value
                    default: break
                    }
                    n += 2
                }
            case "error":
                failure = String(line.dropFirst(6))
            default:
                break
            }
        }
        if status != 0 || !finished {
            throw EngineError(message: "A tradução parou" + (failure.isEmpty ? " (saída \(status))." : ": \(failure)."))
        }
        return stats
    }

    // MARK: The Switch's card folder

    /// Assembles `destination`/<name>/switch/<folder>/ with everything the console needs: the
    /// runner, its files, the code already translated for the Switch and, if asked, the disc.
    /// With `keys` (the player's prod.keys) the game's NSP forwarder goes beside it.
    func package(_ disc: URL, info: DiscInfo, port: Port, destination: URL, includeDisc: Bool, keys: URL? = nil,
                 step: (String) -> Void, progress: (Double) -> Void) throws -> (root: URL, stats: TranslationStats, nsp: Forwarder?) {
        let fm = FileManager.default
        let source = portFolder(port).appendingPathComponent("switch", isDirectory: true)
        let nro = source.appendingPathComponent("\(port.target).nro")
        guard fm.fileExists(atPath: nro.path) else {
            throw EngineError(message: "Este app foi montado sem o programa do Switch de \(port.name) (\(port.target).nro).")
        }
        let root = destination.appendingPathComponent("\(port.name) (\(info.id))", isDirectory: true)
        let folder = root.appendingPathComponent("switch/\(port.switchFolder(for: info.id))", isDirectory: true)
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)

        // Replaces a file the app wrote before; nothing else in the folder is touched.
        func put(_ from: URL, _ name: String, keep: Bool = false) throws {
            let to = folder.appendingPathComponent(name)
            if fm.fileExists(atPath: to.path) {
                if keep { return }
                try fm.removeItem(at: to)
            }
            try fm.copyItem(at: from, to: to)
        }

        step("Copiando o programa do Switch")
        try put(nro, nro.lastPathComponent)
        try put(source.appendingPathComponent("controls.ini"), "controls.ini", keep: true)   // the player's edits stay
        for guide in ["LEIA-ME.txt", "IMAGEM.txt", "TEXTURAS.txt"] {
            let file = source.appendingPathComponent(guide)
            if fm.fileExists(atPath: file.path) { try put(file, guide) }
        }
        // The configuration goes beside the NRO under the name its runner looks for; the
        // translation below reads that copy, so the console finds the image made from it valid.
        var shipped: URL?
        if let config = try config(port, id: info.id) {
            let name = port.config ?? "game.cfg"
            try put(config, name)
            shipped = folder.appendingPathComponent(name)
        }

        step("Traduzindo o código do jogo para o Switch")
        // What the game taught the Mac runner goes along, so the console translates nothing again.
        let cache = folder.appendingPathComponent("cache", isDirectory: true)
        var taught: URL?
        if port.isGeneric {
            try fm.createDirectory(at: cache, withIntermediateDirectories: true)
            let copy = cache.appendingPathComponent("learned.cfg")
            try? fm.removeItem(at: copy)
            if let source = learned(info.id) { try fm.copyItem(at: source, to: copy) }
            taught = copy
        }
        let stats = try translate(disc, config: shipped, cache: cache, forSwitch: true, exact: exact(port, id: info.id),
                                  auto: port.isGeneric, learned: taught, progress: progress)

        let pack = try texturePack(info.id)
        if fm.fileExists(atPath: pack.path) {
            step("Copiando as texturas ampliadas")
            try put(pack, "textures.hdpack")
        }
        if includeDisc {
            step("Copiando a imagem do disco")
            // Only one image may sit beside the NRO: the runner opens the first it finds.
            let size = (try? fm.attributesOfItem(atPath: disc.path)[.size] as? Int) ?? nil
            let to = folder.appendingPathComponent(disc.lastPathComponent)
            let present = (try? fm.attributesOfItem(atPath: to.path)[.size] as? Int) ?? nil
            if present == nil || present != size { try put(disc, disc.lastPathComponent) }
        }
        var forwarder: Forwarder?
        if let keys {
            step("Gerando o NSP")
            forwarder = try self.forwarder(info: info, port: port, keys: keys, into: root)
        }
        let menu = forwarder.map { made in
            """
            O icone do menu do Switch e o arquivo "\(made.nsp.lastPathComponent)", ao lado desta nota: instale-o
            uma vez pelo DBI (Install title from SD ou pelo MTP, em "SD Card install"). Ele so abre o
            programa que esta no cartao, entao continua valendo quando a pasta do jogo e atualizada.
            """
        } ?? """
            Esta pasta foi gerada sem o icone do menu do Switch (o arquivo .nsp). Sem ele o jogo abre
            pelo Homebrew Menu; um .nsp ja instalado para este jogo continua valendo.
            """
        let note = """
        \(port.name) (\(info.id)) - pasta montada pelo GC Recomp NX

        1. Copie a pasta "switch" que esta aqui para a raiz do cartao SD do Switch (junte com a
           pasta switch que ja existe no cartao).
        2. \(includeDisc ? "A imagem do disco ja esta na pasta do jogo." : "Coloque a imagem do disco (.rvz, .iso ou .gcm) em switch/\(port.switchFolder(for: info.id))/, ao lado do arquivo .nro.")
        3. No Switch, abra o icone do jogo no menu, se o .nsp estiver instalado, ou o Homebrew Menu
           segurando R ao abrir um jogo, e escolha "\(port.menuTitle)".
           O LEIA-ME.txt da pasta do jogo traz os detalhes e os controles.

        O codigo do jogo ja foi traduzido neste Mac (cache/\(info.id).gcbe: \(stats.functions) funcoes), entao a
        primeira abertura no console nao precisa traduzir. Se o console nao aceitar essa traducao,
        ele traduz de novo sozinho, com uma barra de progresso.

        \(menu)
        """
        try (note + "\n").write(to: root.appendingPathComponent("COMO USAR.txt"), atomically: true, encoding: .utf8)
        return (root, stats, forwarder)
    }

    // MARK: Larger textures (docs/LABORATORIO.md, "Texturas ampliadas")

    /// What a game has towards its pack of larger textures.
    struct TextureState: Equatable {
        var recordings = 0           // dump files: the Mac's, the console's, imported ones
        var recordedBytes: Int64 = 0
        var packBytes: Int64?        // nil: no pack yet
        var summary: String?         // what the last build said: "293 of 338 textures enlarged; ..."
    }

    var packer: URL { resources.appendingPathComponent("bin/hdpack") }
    /// textures.hdpack beside the saves and the cache: where the Mac's runner reads it, and what
    /// `package` puts in the card's folder.
    func texturePack(_ id: String) throws -> URL { try gameFolder(id).appendingPathComponent("textures.hdpack") }
    func texturesFolder(_ id: String) throws -> URL {
        let folder = try gameFolder(id).appendingPathComponent("textures", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }
    func macDump(_ id: String) throws -> URL { try texturesFolder(id).appendingPathComponent("mac.dump") }
    func consoleDump(_ id: String) throws -> URL { try texturesFolder(id).appendingPathComponent("switch.dump") }

    func dumps(_ id: String) -> [URL] {
        guard let folder = try? texturesFolder(id),
              let files = try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.fileSizeKey]) else { return [] }
        return files.filter { $0.pathExtension == "dump" && Engine.isDump($0) }.sorted { $0.lastPathComponent < $1.lastPathComponent }
    }

    /// A dump starts with a record: "GCTD" and its size.
    static func isDump(_ file: URL) -> Bool {
        guard let handle = try? FileHandle(forReadingFrom: file) else { return false }
        defer { try? handle.close() }
        return (try? handle.read(upToCount: 4)) == Data("GCTD".utf8)
    }

    func textureState(_ id: String) -> TextureState {
        var state = TextureState()
        func size(_ file: URL) -> Int64 { Int64((try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0) }
        for dump in dumps(id) {
            state.recordings += 1
            state.recordedBytes += size(dump)
        }
        if let pack = try? texturePack(id), FileManager.default.fileExists(atPath: pack.path) {
            state.packBytes = size(pack)
            if let folder = try? texturesFolder(id),
               let text = try? String(contentsOf: folder.appendingPathComponent("pack.txt"), encoding: .utf8) {
                state.summary = text.trimmingCharacters(in: .whitespacesAndNewlines)
            }
        }
        return state
    }

    /// Takes in a dump made elsewhere (textures.dump of the card, "texture_dump = 1" in settings.ini).
    @discardableResult
    func importDump(_ file: URL, id: String) throws -> URL {
        guard Engine.isDump(file) else {
            throw EngineError(message: "\(file.lastPathComponent) não é uma gravação de texturas (textures.dump) feita pelo jogo.")
        }
        let fm = FileManager.default
        let folder = try texturesFolder(id)
        if file.deletingLastPathComponent().standardizedFileURL == folder.standardizedFileURL { return file }
        var number = 1
        var to = folder.appendingPathComponent("importado-1.dump")
        while fm.fileExists(atPath: to.path) {
            if fm.contentsEqual(atPath: to.path, andPath: file.path) { return to }
            number += 1
            to = folder.appendingPathComponent("importado-\(number).dump")
        }
        try fm.copyItem(at: file, to: to)
        return to
    }

    /// Enlarges the recorded textures with the system's super-resolution scaler and builds the
    /// game's textures.hdpack from every recording: interface 4x, the rest 2x by how the game
    /// draws each one, plus the port's own list (faces, signs) when it has one. Returns what the
    /// tool said at the end. Enlarged images are kept between builds, so a second one is quick.
    func buildTextures(info: DiscInfo, port: Port, step: @escaping (String) -> Void,
                       progress: @escaping (Double) -> Void) throws -> String {
        let fm = FileManager.default
        guard fm.isExecutableFile(atPath: packer.path) else {
            throw EngineError(message: "Este app foi montado sem a ferramenta de texturas (hdpack).")
        }
        let recordings = dumps(info.id)
        guard !recordings.isEmpty else {
            throw EngineError(message: "Ainda não há texturas gravadas deste jogo. Jogue no Mac com \"Gravar as texturas\" ligado, ou traga o textures.dump do cartão.")
        }
        let folder = try texturesFolder(info.id)
        let pack = try texturePack(info.id)
        let part = folder.appendingPathComponent("textures.hdpack.part")
        try? fm.removeItem(at: part)
        var arguments = ["build", part.path, "--cache", folder.appendingPathComponent("cache", isDirectory: true).path,
                         "--report", folder.appendingPathComponent("report.txt").path]
        // The player's own list beside the saves wins over the port's.
        let own = try gameFolder(info.id).appendingPathComponent("textures.rules")
        let shipped = portFolder(port).appendingPathComponent("textures.rules")
        if let rules = [own, shipped].first(where: { fm.fileExists(atPath: $0.path) }) { arguments += ["--rules", rules.path] }
        arguments += recordings.map(\.path)

        step("Lendo as texturas gravadas")
        var total = 0, summary = "", last = ""
        let status = try run(packer, arguments) { line in
            last = line
            let words = line.split(separator: " ").map(String.init)
            if words.count > 3, words[0] == "hdpack:", words[2] == "textures", words[3] == "in", let count = Int(words[1]) {
                total += count
            } else if words.count > 2, words[0] == "hdpack:", words[2] == "images,", let done = Int(words[1]) {
                step("Ampliando as texturas (\(done))")
                if total > 0 { progress(min(1, Double(done) / Double(total))) }
            } else if line.contains("fetching the scaler's model") {
                step("O macOS está baixando o modelo de ampliação")
            } else if line.contains("textures enlarged") {
                summary = line
            }
        }
        guard status == 0, fm.fileExists(atPath: part.path) else {
            try? fm.removeItem(at: part)
            // The tool needs macOS 26: before that the system has no super-resolution scaler.
            let old = !ProcessInfo.processInfo.isOperatingSystemAtLeast(OperatingSystemVersion(majorVersion: 26, minorVersion: 0, patchVersion: 0))
            throw EngineError(message: old ? "A ampliação das texturas precisa do macOS 26 ou mais novo."
                                           : "A ampliação das texturas parou: \(last.isEmpty ? "saída \(status)" : last)")
        }
        try? fm.removeItem(at: pack)
        try fm.moveItem(at: part, to: pack)
        try? summary.write(to: folder.appendingPathComponent("pack.txt"), atomically: true, encoding: .utf8)
        return summary
    }

    // MARK: The Mac's runner

    /// The game on the Mac: saves, cache and settings in the game's folder of the library.
    func player(_ disc: URL, info: DiscInfo, port: Port, windowed: Bool, recordTextures: Bool = false,
                extra: [String] = []) throws -> Process {
        let program = resources.appendingPathComponent("bin/\(port.target)")
        guard FileManager.default.isExecutableFile(atPath: program.path) else {
            throw EngineError(message: "Este app foi montado sem o programa de Mac de \(port.name).")
        }
        let folder = try gameFolder(info.id)
        let lib = resources.appendingPathComponent("lib", isDirectory: true)
        var environment = ProcessInfo.processInfo.environment
        // OpenGL ES 3.1 on a Mac: ANGLE's Vulkan backend over SwiftShader, which draws on the CPU.
        environment["SDL_VIDEO_EGL_DRIVER"] = lib.appendingPathComponent("libEGL.dylib").path
        environment["SDL_VIDEO_GL_DRIVER"] = lib.appendingPathComponent("libGLESv2.dylib").path
        environment["ANGLE_DEFAULT_PLATFORM"] = "vulkan"
        environment["VK_ICD_FILENAMES"] = lib.appendingPathComponent("vk_swiftshader_icd.json").path
        if let config = try config(port, id: info.id) { environment[port.configEnv] = config.path }
        // The textures the game draws go to the game's dump, for the larger-texture pack; one the
        // pack already has is not written again.
        if recordTextures { environment["GCRT_TEXTURE_DUMP"] = try macDump(info.id).path }
        let process = Process()
        process.executableURL = program
        process.currentDirectoryURL = folder
        process.environment = environment
        process.arguments = [disc.path, folder.appendingPathComponent("saves").path, folder.appendingPathComponent("cache").path]
            + (windowed ? ["--windowed"] : []) + extra
        return process
    }
}
