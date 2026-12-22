// The Switch's side of the app: the NSP forwarder (the game's icon on the console's menu), its
// cover, and sending the card folder to the console over USB.
//
// The forwarder is nx-hbloader set to start the game's NRO from the card. The bundle carries the
// loader already compiled, with a marked place for the NRO's path, and the native tools that
// pack it (Contents/Resources/switch and bin); the player's own console keys sign the package.
// The keys are read where the player keeps them: the app copies nothing but the lines the packer
// uses, into a private file it removes when the package is made.
//
// Sending uses the MTP code of Switch Transfer (tools/switch-transfer/Sources), with the console
// in DBI's "Run MTP responder".
import AppKit
import CryptoKit
import Foundation

struct Forwarder {
    let nsp: URL
    let titleID: String
    let title: String
}

extension Engine {
    var switchTools: URL { resources.appendingPathComponent("switch", isDirectory: true) }

    /// Whether this bundle was built with what the NSP needs (a build without the Switch SDK is not).
    var canMakeNSP: Bool {
        let fm = FileManager.default
        return fm.fileExists(atPath: switchTools.appendingPathComponent("loader.elf").path)
            && fm.fileExists(atPath: switchTools.appendingPathComponent("hbl.json").path)
            && ["elf2nso", "npdmtool", "nacptool", "hacbrewpack"].allSatisfy {
                fm.isExecutableFile(atPath: resources.appendingPathComponent("bin/\($0)").path)
            }
    }

    /// Where a prod.keys is looked for before the player points at one: hactool's usual place,
    /// beside the app, and a ProdKeys folder beside the app's folder.
    var defaultKeys: URL? {
        let home = FileManager.default.homeDirectoryForCurrentUser
        let beside = Bundle.main.bundleURL.deletingLastPathComponent()
        return [home.appendingPathComponent(".switch/prod.keys"), beside.appendingPathComponent("prod.keys"),
                beside.deletingLastPathComponent().appendingPathComponent("ProdKeys/prod.keys")]
            .first { FileManager.default.fileExists(atPath: $0.path) }
    }

    /// The forwarder's title ID: the port's own, or one made from the disc's ID (always the same
    /// for the same game, so that installing again replaces the title instead of adding one).
    func titleID(_ port: Port, id: String) -> String {
        if let own = port.titleID { return own }
        let digest = Insecure.SHA1.hash(data: Data("gc-recomp-nx:\(id)".utf8))
        return "0100" + digest.prefix(4).map { String(format: "%02x", $0) }.joined() + "0000"
    }

    /// The name the console's menu shows.
    func title(_ port: Port, info: DiscInfo) -> String {
        if !port.isGeneric { return port.menuTitle }
        let name = info.name.trimmingCharacters(in: .whitespaces)
        return name.isEmpty ? "GC NX (\(info.id))" : name
    }

    // MARK: Cover

    /// The player's cover for a game, kept in the game's folder of the library.
    func coverFile(_ id: String) throws -> URL { try gameFolder(id).appendingPathComponent("capa.jpg") }

    /// A 256x256 JPEG, the menu icon's format, from what `draw` paints.
    private func icon(_ draw: (NSRect) -> Void) throws -> Data {
        guard let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 256, pixelsHigh: 256, bitsPerSample: 8, samplesPerPixel: 4,
                                            hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0),
              let context = NSGraphicsContext(bitmapImageRep: bitmap) else { throw EngineError(message: "Não consegui desenhar a capa.") }
        bitmap.size = NSSize(width: 256, height: 256)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = context
        let bounds = NSRect(x: 0, y: 0, width: 256, height: 256)
        NSColor.black.setFill()
        bounds.fill()
        draw(bounds)
        context.flushGraphics()
        NSGraphicsContext.restoreGraphicsState()
        // The console refuses an icon over 128 KiB.
        for quality in [0.92, 0.8, 0.65, 0.5] {
            if let data = bitmap.representation(using: .jpeg, properties: [.compressionFactor: quality]) {
                let plain = Engine.withoutMetadata(data)
                if plain.count <= 0x20000 { return plain }
            }
        }
        throw EngineError(message: "Não consegui gravar a capa em JPEG.")
    }

    /// A JPEG without its metadata segments (Exif, colour profile: APP1 to APP15), which AppKit
    /// writes and the console's menu has no use for; the picture's own data is untouched.
    static func withoutMetadata(_ jpeg: Data) -> Data {
        let bytes = [UInt8](jpeg)
        guard bytes.count > 4, bytes[0] == 0xFF, bytes[1] == 0xD8 else { return jpeg }
        var out: [UInt8] = [0xFF, 0xD8]
        var at = 2
        while at + 4 <= bytes.count, bytes[at] == 0xFF {
            let marker = bytes[at + 1]
            if marker == 0xDA { break }   // start of scan: the rest is the picture
            let length = Int(bytes[at + 2]) << 8 | Int(bytes[at + 3])
            guard length >= 2, at + 2 + length <= bytes.count else { return jpeg }
            if !(0xE1...0xEF).contains(marker) { out.append(contentsOf: bytes[at..<(at + 2 + length)]) }
            at += 2 + length
        }
        out.append(contentsOf: bytes[at...])
        return Data(out)
    }

    /// Any image as the game's cover: cut to a square from its middle and scaled.
    func setCover(_ image: URL, id: String) throws {
        // A JPEG already in the icon's format goes in as it is, without a second compression.
        if let data = try? Data(contentsOf: image), data.count <= 0x20000, data.starts(with: [0xFF, 0xD8]),
           let bitmap = NSBitmapImageRep(data: data), bitmap.pixelsWide == 256, bitmap.pixelsHigh == 256 {
            try Engine.withoutMetadata(data).write(to: try coverFile(id), options: .atomic)
            return
        }
        guard let picture = NSImage(contentsOf: image), picture.size.width > 0, picture.size.height > 0 else {
            throw EngineError(message: "\(image.lastPathComponent) não é uma imagem que eu consiga abrir.")
        }
        let side = min(picture.size.width, picture.size.height)
        let from = NSRect(x: (picture.size.width - side) / 2, y: (picture.size.height - side) / 2, width: side, height: side)
        let data = try icon { bounds in
            NSGraphicsContext.current?.imageInterpolation = .high
            picture.draw(in: bounds, from: from, operation: .sourceOver, fraction: 1)
        }
        try data.write(to: try coverFile(id), options: .atomic)
    }

    /// The icon a port's NRO carries in its asset section (what the Homebrew Menu shows), if any.
    func nroIcon(_ port: Port) -> Data? {
        guard let nro = try? Data(contentsOf: portFolder(port).appendingPathComponent("switch/\(port.target).nro")), nro.count > 0x20 else { return nil }
        func word(_ at: Int, _ bytes: Int) -> Int {
            guard at >= 0, at + bytes <= nro.count else { return -1 }
            return (0..<bytes).reduce(0) { $0 | Int(nro[nro.startIndex + at + $1]) << (8 * $1) }
        }
        let assets = word(0x18, 4)                      // the NRO's size: the assets follow it
        guard assets > 0, assets + 0x18 <= nro.count, nro[(nro.startIndex + assets)..<(nro.startIndex + assets + 4)].elementsEqual("ASET".utf8) else { return nil }
        let offset = word(assets + 8, 8), size = word(assets + 16, 8)
        guard size > 4, size <= 0x20000, offset > 0, assets + offset + size <= nro.count else { return nil }
        let icon = nro.subdata(in: (nro.startIndex + assets + offset)..<(nro.startIndex + assets + offset + size))
        return icon.starts(with: [0xFF, 0xD8]) ? icon : nil
    }

    /// The cover the NSP gets: the player's, the one the port's NRO carries, or one drawn here
    /// with the game's name.
    func cover(_ port: Port, info: DiscInfo) throws -> Data {
        if let own = try? Data(contentsOf: try coverFile(info.id)), !own.isEmpty { return own }
        if !port.isGeneric, let carried = nroIcon(port) { return carried }
        let title = self.title(port, info: info)
        return try icon { bounds in
            NSGradient(starting: NSColor(calibratedRed: 0.36, green: 0.22, blue: 0.80, alpha: 1),
                       ending: NSColor(calibratedRed: 0.10, green: 0.07, blue: 0.30, alpha: 1))?.draw(in: bounds, angle: -90)
            NSColor.white.withAlphaComponent(0.10).setFill()
            NSBezierPath(ovalIn: NSRect(x: 128, y: 108, width: 190, height: 190)).fill()
            NSBezierPath(ovalIn: NSRect(x: 198, y: 178, width: 50, height: 50)).fill()
            let paragraph = NSMutableParagraphStyle()
            paragraph.alignment = .left
            paragraph.lineBreakMode = .byWordWrapping
            let size: CGFloat = title.count > 28 ? 22 : title.count > 16 ? 26 : 32
            (title as NSString).draw(with: NSRect(x: 18, y: 54, width: 220, height: 150), options: [.usesLineFragmentOrigin],
                                     attributes: [.font: NSFont.systemFont(ofSize: size, weight: .bold), .foregroundColor: NSColor.white,
                                                  .paragraphStyle: paragraph])
            (info.id as NSString).draw(at: NSPoint(x: 18, y: 20),
                                       withAttributes: [.font: NSFont.monospacedSystemFont(ofSize: 15, weight: .semibold),
                                                        .foregroundColor: NSColor.white.withAlphaComponent(0.75)])
        }
    }

    // MARK: NSP forwarder

    /// Builds the game's NSP into `root` and returns it. `keys` is the player's prod.keys.
    func forwarder(info: DiscInfo, port: Port, keys: URL, into root: URL) throws -> Forwarder {
        let fm = FileManager.default
        guard canMakeNSP else { throw EngineError(message: "Este app foi montado sem as ferramentas do NSP.") }
        let titleID = self.titleID(port, id: info.id)
        let title = self.title(port, info: info)
        let nro = "sdmc:/switch/\(port.switchFolder(for: info.id))/\(port.target).nro"

        // Only the keys the packer uses; its 2019 reader also refuses some newer entries.
        guard let all = try? Data(contentsOf: keys) else { throw EngineError(message: "Não consegui ler o arquivo de chaves \(keys.lastPathComponent).") }
        let wanted = String(decoding: all, as: UTF8.self).split(whereSeparator: \.isNewline).filter { line in
            let name = line.split(separator: "=", maxSplits: 1).first.map { $0.trimmingCharacters(in: .whitespaces) } ?? ""
            return line.contains("=") && (name == "header_key" || (name.hasPrefix("key_area_key_application_") && name.count == 27))
        }
        guard wanted.contains(where: { $0.hasPrefix("header_key") || $0.trimmingCharacters(in: .whitespaces).hasPrefix("header_key") }), wanted.count >= 2 else {
            throw EngineError(message: "\(keys.lastPathComponent) não tem as chaves do console que o NSP usa (header_key e key_area_key_application). É o prod.keys do seu Switch?")
        }

        let work = fm.temporaryDirectory.appendingPathComponent("gc-recomp-nx-nsp-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: work, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        defer { try? fm.removeItem(at: work) }
        for folder in ["exefs", "control", "nsp", "nca", "temp", "backup"] {
            try fm.createDirectory(at: work.appendingPathComponent(folder), withIntermediateDirectories: true)
        }
        func tool(_ name: String, _ arguments: [String]) throws {
            var said: [String] = []
            let status = try run(resources.appendingPathComponent("bin/\(name)"), arguments, directory: work) { said.append($0) }
            guard status == 0 else {
                throw EngineError(message: "O NSP parou em \(name)" + (said.last.map { ": \($0)" } ?? " (saída \(status))."))
            }
        }

        // The loader, with the NRO's path written over its marked place.
        var loader = try Data(contentsOf: switchTools.appendingPathComponent("loader.elf"))
        let marker = Data("GCNX-NRO-PATH:".utf8), room = 255
        guard let place = loader.range(of: marker), place.lowerBound + room <= loader.count, nro.utf8.count < room else {
            throw EngineError(message: "O carregador do NSP deste app não tem lugar para o caminho do jogo.")
        }
        loader.replaceSubrange(place.lowerBound..<(place.lowerBound + room), with: Data(nro.utf8) + Data(count: room - nro.utf8.count))
        try loader.write(to: work.appendingPathComponent("loader.elf"))
        try tool("elf2nso", ["loader.elf", "exefs/main"])

        // Program description: nx-hbloader's own under this title's ID, as an application (its
        // file declares a system applet, which the console refuses for an installed title).
        guard var npdm = try JSONSerialization.jsonObject(with: Data(contentsOf: switchTools.appendingPathComponent("hbl.json"))) as? [String: Any] else {
            throw EngineError(message: "A descrição do carregador (hbl.json) deste app está ilegível.")
        }
        npdm["name"] = String(port.target.prefix(15))
        if var capabilities = npdm["kernel_capabilities"] as? [[String: Any]] {
            for index in capabilities.indices where capabilities[index]["type"] as? String == "application_type" {
                capabilities[index]["value"] = 1
            }
            npdm["kernel_capabilities"] = capabilities
        }
        for prefix in ["title_id", "program_id"] {
            for suffix in ["", "_range_min", "_range_max"] { npdm[prefix + suffix] = "0x" + titleID }
        }
        try JSONSerialization.data(withJSONObject: npdm, options: [.prettyPrinted]).write(to: work.appendingPathComponent("npdm.json"))
        try tool("npdmtool", ["npdm.json", "exefs/main.npdm"])

        // Control data: name, publisher, version and the cover.
        try tool("nacptool", ["--create", title, port.author, port.version, "control/control.nacp"])
        try cover(port, info: info).write(to: work.appendingPathComponent("control/icon_AmericanEnglish.dat"))

        let keyFile = work.appendingPathComponent("keys.txt")
        fm.createFile(atPath: keyFile.path, contents: Data((wanted.joined(separator: "\n") + "\n").utf8), attributes: [.posixPermissions: 0o600])
        try tool("hacbrewpack", ["-k", "keys.txt", "--titleid", titleID, "--titlename", title, "--titlepublisher", port.author,
                                 "--exefsdir", "exefs", "--controldir", "control", "--noromfs", "--nologo",
                                 "--nspdir", "nsp", "--ncadir", "nca", "--tempdir", "temp", "--backupdir", "backup"])
        try? fm.removeItem(at: keyFile)

        let made = work.appendingPathComponent("nsp/\(titleID).nsp")
        guard fm.fileExists(atPath: made.path) else { throw EngineError(message: "O empacotador terminou sem gravar o NSP.") }
        // One NSP per folder: an older one of this game, under another name, would be installed too.
        for old in (try? fm.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? [] where old.pathExtension.lowercased() == "nsp" {
            try fm.removeItem(at: old)
        }
        let safe = title.map { "/:\\".contains($0) ? "-" : $0 }
        let nsp = root.appendingPathComponent("\(String(safe)) [\(titleID)][v0].nsp")
        try fm.moveItem(at: made, to: nsp)
        try fm.setAttributes([.posixPermissions: 0o644], ofItemAtPath: nsp.path)
        return Forwarder(nsp: nsp, titleID: titleID, title: title)
    }

    // MARK: Sending to the console

    /// Brings the game's textures.dump from the card (written by the console with "texture_dump = 1"
    /// in the game's settings.ini) into the game's recordings. Only reads the card.
    func fetchDump(info: DiscInfo, port: Port, step: @escaping (String) -> Void, progress: @escaping (Double) -> Void) throws -> String {
        let fm = FileManager.default
        let name = port.switchFolder(for: info.id)
        let store: MTPStore
        do { store = try MTPStore(releasing: true) } catch { throw EngineError(message: error.localizedDescription) }
        defer { store.close() }
        guard let card = try store.roots().first(where: { $0.name.contains("SD Card") && !$0.name.contains("install") }) else {
            throw EngineError(message: "O console não mostrou o cartão SD pelo MTP.")
        }
        guard let switchFolder = try store.list(card).first(where: { $0.isFolder && $0.name.lowercased() == "switch" }),
              let folder = try store.list(switchFolder).first(where: { $0.isFolder && $0.name == name }) else {
            throw EngineError(message: "O cartão não tem a pasta switch/\(name). Envie o jogo primeiro.")
        }
        guard let dump = try store.list(folder).first(where: { !$0.isFolder && $0.name == "textures.dump" }) else {
            throw EngineError(message: "O cartão não tem textures.dump em switch/\(name). Ponha \"texture_dump = 1\" no settings.ini dessa pasta e jogue no console.")
        }
        step("Trazendo textures.dump do cartão")
        let to = try consoleDump(info.id)
        let part = to.appendingPathExtension("part")
        try? fm.removeItem(at: part)
        try store.download(dump, to: part) { _, done, total in if total > 0 { progress(Double(done) / Double(total)) } }
        guard Engine.isDump(part) else {
            try? fm.removeItem(at: part)
            throw EngineError(message: "O textures.dump do cartão não é uma gravação de texturas.")
        }
        // The console's file only grows, so the newer one takes the older one's place.
        try? fm.removeItem(at: to)
        try fm.moveItem(at: part, to: to)
        return "textures.dump do cartão: \(ByteCountFormatter.string(fromByteCount: Int64(dump.size), countStyle: .file))"
    }

    /// Sends a folder made by `package` to the console's card, into sdmc:/switch/<folder>/, and,
    /// if asked, its NSP to DBI's installer. What the player made on the console stays: saves and
    /// settings are not in the folder, controls.ini is kept when the card has one, and a disc
    /// image already there with the same size is not sent again. Returns what was done, line by line.
    func send(root: URL, info: DiscInfo, port: Port, install: Bool,
              step: @escaping (String) -> Void, progress: @escaping (Double) -> Void) throws -> [String] {
        let fm = FileManager.default
        let name = port.switchFolder(for: info.id)
        let local = root.appendingPathComponent("switch/\(name)", isDirectory: true)
        guard fm.fileExists(atPath: local.path) else { throw EngineError(message: "Gere a pasta do Switch antes de enviar.") }
        let store: MTPStore
        do { store = try MTPStore(releasing: true) } catch { throw EngineError(message: error.localizedDescription) }
        defer { store.close() }
        var report: [String] = []
        let bytes: Progress = { _, done, total in if total > 0 { progress(Double(done) / Double(total)) } }
        func size(_ file: URL) -> UInt64 { ((try? fm.attributesOfItem(atPath: file.path)[.size] as? UInt64) ?? nil) ?? 0 }

        let roots = try store.roots()
        guard let card = roots.first(where: { $0.name.contains("SD Card") && !$0.name.contains("install") }) else {
            throw EngineError(message: "O console não mostrou o cartão SD pelo MTP.")
        }
        let top = try store.list(card)
        let switchFolder = try top.first(where: { $0.isFolder && $0.name.lowercased() == "switch" }) ?? store.makeFolder(named: "switch", in: card)
        let target: RemoteEntry
        if let present = try store.list(switchFolder).first(where: { $0.isFolder && $0.name == name }) {
            target = present
        } else {
            target = try store.makeFolder(named: name, in: switchFolder)
            report.append("criada a pasta switch/\(name) no cartão")
        }

        /// Sends one file and reads it back: whole for a file up to 64 MiB, by size above that.
        func put(_ file: URL, into folder: RemoteEntry, shown: String) throws {
            step("Enviando \(shown)")
            try store.uploadItem(file, into: folder, progress: bytes)
            guard let sent = try store.list(folder).first(where: { !$0.isFolder && $0.name == file.lastPathComponent }), sent.size == size(file) else {
                throw EngineError(message: "\(shown) não chegou inteiro ao cartão.")
            }
            if sent.size <= 64 << 20 {
                step("Conferindo \(shown)")
                let back = fm.temporaryDirectory.appendingPathComponent("gc-recomp-nx-back-\(UUID().uuidString)")
                defer { try? fm.removeItem(at: back) }
                try store.download(sent, to: back, progress: bytes)
                guard fm.contentsEqual(atPath: back.path, andPath: file.path) else {
                    throw EngineError(message: "\(shown) voltou do cartão diferente do que foi enviado.")
                }
                report.append("\(shown): enviado e conferido byte a byte (\(sent.size) bytes)")
            } else {
                report.append("\(shown): enviado e conferido pelo tamanho (\(sent.size) bytes)")
            }
        }

        let onCard = try store.list(target)
        let items = try fm.contentsOfDirectory(at: local, includingPropertiesForKeys: nil)
            .filter { !$0.lastPathComponent.hasPrefix(".") }.sorted { $0.lastPathComponent < $1.lastPathComponent }
        for item in items {
            let leaf = item.lastPathComponent
            var isFolder: ObjCBool = false
            fm.fileExists(atPath: item.path, isDirectory: &isFolder)
            if isFolder.boolValue {
                // Only the files of the folder go: what the console keeps in its copy (shaders,
                // other caches) is not touched.
                let remote = try onCard.first(where: { $0.isFolder && $0.name == leaf }) ?? store.makeFolder(named: leaf, in: target)
                for file in try fm.contentsOfDirectory(at: item, includingPropertiesForKeys: nil).sorted(by: { $0.lastPathComponent < $1.lastPathComponent })
                where !file.lastPathComponent.hasPrefix(".") && !file.hasDirectoryPath {
                    try put(file, into: remote, shown: "\(leaf)/\(file.lastPathComponent)")
                }
                continue
            }
            let present = onCard.first { !$0.isFolder && $0.name == leaf }
            if leaf == "controls.ini", present != nil {
                report.append("controls.ini: mantido o do cartão")
                continue
            }
            if Engine.discExtensions.contains(item.pathExtension.lowercased()) {
                if let present, present.size == size(item) {
                    report.append("\(leaf): já está no cartão com o mesmo tamanho, não foi enviado de novo")
                    continue
                }
                for other in onCard where !other.isFolder && other.name != leaf
                    && Engine.discExtensions.contains((other.name as NSString).pathExtension.lowercased()) {
                    report.append("atenção: o cartão já tem outra imagem de disco nessa pasta (\(other.name)); o jogo abre a primeira que achar")
                }
            }
            try put(item, into: target, shown: leaf)
        }

        if install {
            let packages = ((try? fm.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? []).filter { $0.pathExtension.lowercased() == "nsp" }
            guard let nsp = packages.first else { throw EngineError(message: "A pasta não tem um NSP para instalar. Gere a pasta com o NSP ligado.") }
            guard let installer = roots.first(where: { $0.name.contains("SD Card install") }) else {
                throw EngineError(message: "O DBI não mostrou o armazenamento \"SD Card install\".")
            }
            step("Instalando o NSP pelo DBI")
            try store.upload(file: nsp, into: installer, progress: bytes)
            let title = self.title(port, info: info)
            if let games = roots.first(where: { $0.name.contains("Installed games") }),
               try store.list(games).contains(where: { $0.name.lowercased().contains(title.lowercased()) }) {
                report.append("NSP instalado: \"\(title)\" aparece na lista de jogos instalados do console")
            } else {
                report.append("NSP entregue ao instalador do DBI; não consegui confirmar \"\(title)\" na lista de jogos instalados")
            }
        }
        return report
    }
}
