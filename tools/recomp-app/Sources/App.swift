// GC Recomp NX: a GameCube disc in, its Nintendo Switch card folder out.
// The window takes a disc image, says which runner serves it, translates its PowerPC code to
// ARM64, assembles the folder that goes on the Switch's card and can start the game on the Mac.
// The work is in Engine.swift; with arguments the program runs the same steps without the
// window (Main, at the end), which is how they are tested.
import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// What the window takes: a disc image, or a compressed file with one inside.
let openExtensions = Engine.discExtensions.union(Engine.archiveExtensions)

func sizeText(_ bytes: Int) -> String {
    ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file)
}

func countText(_ value: Int) -> String {
    let formatter = NumberFormatter()
    formatter.numberStyle = .decimal
    formatter.locale = Locale(identifier: "pt_BR")
    return formatter.string(from: NSNumber(value: value)) ?? String(value)
}

@MainActor
final class Model: ObservableObject {
    @Published var disc: URL?
    @Published var info: DiscInfo?
    @Published var port = Port.generic
    @Published var stats: TranslationStats?          // of the last translation for the Switch
    @Published var packageFolder: URL?
    @Published var includeDisc = true
    @Published var makeNSP = UserDefaults.standard.object(forKey: "makeNSP") as? Bool ?? true
    @Published var keys: URL? = UserDefaults.standard.string(forKey: "keysPath").map { URL(fileURLWithPath: $0) }
    @Published var cover: NSImage?                   // the game's cover, as the NSP gets it
    @Published var nsp: URL?                         // of the last folder made
    @Published var installNSP = true
    @Published var sent: [String] = []               // what the last sending did
    @Published var exact = false                     // generic runner: the exact translation
    @Published var busy = false
    @Published var activity = ""
    @Published var progress: Double?
    @Published var playing = false
    @Published var recordTextures = UserDefaults.standard.bool(forKey: "recordTextures") {
        didSet { UserDefaults.standard.set(recordTextures, forKey: "recordTextures") }
    }
    @Published var textures = Engine.TextureState()   // the open game's recordings and pack
    @Published var failure: String?
    @Published var log: [String] = []
    @Published var showLog = false

    let engine = Engine()
    private let work = DispatchQueue(label: "gc-recomp-nx.work")

    init() {
        if keys.map({ !FileManager.default.fileExists(atPath: $0.path) }) ?? true {
            keys = engine.defaultKeys
            // The keys found once stay this Mac's default wherever the app is moved to; the file
            // itself is never copied, into the app or anywhere else.
            if let keys { UserDefaults.standard.set(keys.path, forKey: "keysPath") }
        }
    }
    private var player: Process?

    var ready: Bool { info != nil && !busy }

    var texturesLine: String {
        let size = { (bytes: Int64) in ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file) }
        let recorded = textures.recordings == 0 ? "Nenhuma textura gravada ainda."
            : "\(textures.recordings) \(textures.recordings == 1 ? "gravação" : "gravações") de texturas (\(size(textures.recordedBytes)))."
        guard let pack = textures.packBytes else { return recorded + " Sem pacote." }
        return recorded + " Pacote pronto: \(size(pack))" + (textures.summary.map { " (\($0.split(separator: ";").first.map(String.init) ?? $0))" } ?? "") + "."
    }
    var missing: (mac: Bool, nro: Bool) { engine.missing(port) }

    func note(_ line: String) {
        log.append(line)
        if log.count > 600 { log.removeFirst(log.count - 600) }
    }

    /// Runs `job` off the main thread; `done` gets its result back on it.
    private func background<T>(_ title: String, _ job: @escaping () throws -> T, done: @escaping (T) -> Void) {
        busy = true
        activity = title
        progress = nil
        failure = nil
        work.async {
            let result = Result { try job() }
            DispatchQueue.main.async {
                self.busy = false
                self.progress = nil
                switch result {
                case .success(let value): done(value)
                case .failure(let error):
                    self.failure = error.localizedDescription
                    self.note("erro: \(error.localizedDescription)")
                }
            }
        }
    }

    func open(_ url: URL) {
        guard !busy else { return }
        guard openExtensions.contains(url.pathExtension.lowercased()) else {
            failure = "Escolha uma imagem de disco .iso, .gcm ou .rvz, ou um .zip ou .7z com ela dentro."
            return
        }
        let engine = engine
        let packed = Engine.archiveExtensions.contains(url.pathExtension.lowercased())
        background(packed ? "Descompactando \(url.lastPathComponent)" : "Lendo o disco", { () -> (URL, DiscInfo, (functions: Int, shared: [String], handWritten: Int)?) in
            let disc = try engine.disc(from: url) { fraction in
                DispatchQueue.main.async { self.progress = fraction }
            }
            let info = try engine.info(disc)
            let port = Port.matching(info.id)
            _ = engine.retireGeneratedConfig(info, port: port)
            return (disc, info, port.isGeneric ? try? engine.analysis(disc) : nil)
        }) { disc, info, found in
            if packed { self.note("\(url.lastPathComponent) descompactado: \(disc.lastPathComponent), em \(disc.deletingLastPathComponent().path)") }
            self.disc = disc
            self.info = info
            self.port = Port.matching(info.id)
            self.exact = engine.exact(self.port, id: info.id)
            self.stats = nil
            self.packageFolder = nil
            self.nsp = nil
            self.sent = []
            self.textures = engine.textureState(info.id)
            self.refreshCover()
            self.note("disco: \(info.id) revisão \(info.revision), \"\(info.name)\", executável de \(sizeText(info.executableBytes))")
            if let found {
                self.note("análise automática: \(found.functions) funções fora da descoberta recuperadas; registradores com valor global: "
                          + (found.shared.isEmpty ? "nenhum" : found.shared.joined(separator: ", "))
                          + "; rotinas em assembly traduzidas à parte: \(found.handWritten)")
            }
        }
    }

    func close() {
        guard !busy else { return }
        disc = nil
        info = nil
        stats = nil
        packageFolder = nil
        failure = nil
    }

    func setExact(_ on: Bool) {
        guard let info else { return }
        exact = on
        try? engine.setExact(on, id: info.id)
        stats = nil
    }

    /// The translation alone, into the game's folder of the library: what the disc's code
    /// becomes, without writing a card folder yet.
    func recompile() {
        guard let disc, let info, !busy else { return }
        let engine = engine, port = port
        background("Traduzindo o código do jogo", {
            let cache = try engine.gameFolder(info.id).appendingPathComponent("switch-cache", isDirectory: true)
            return try engine.translate(disc, config: try engine.config(port, id: info.id), cache: cache, forSwitch: true,
                                        exact: engine.exact(port, id: info.id), auto: port.isGeneric,
                                        learned: port.isGeneric ? engine.learned(info.id) : nil) { fraction in
                DispatchQueue.main.async { self.progress = fraction }
            }
        }) { stats in
            self.stats = stats
            self.note("tradução: \(stats.functions) funções, \(sizeText(stats.codeBytes)) de código ARM64 em \(String(format: "%.1f", stats.seconds)) s")
            if !stats.sharedRegisters.isEmpty {
                self.note("análise automática: \(stats.recovered) funções recuperadas; registradores com valor global: "
                          + (stats.sharedRegisters == "none" ? "nenhum" : stats.sharedRegisters)
                          + "; rotinas em assembly traduzidas à parte: \(stats.handWritten)")
            }
        }
    }

    /// The NSP is made when it is asked for, this app can make it and the keys are at hand.
    var nspKeys: URL? {
        guard makeNSP, engine.canMakeNSP, let keys, FileManager.default.fileExists(atPath: keys.path) else { return nil }
        return keys
    }

    func setMakeNSP(_ on: Bool) {
        makeNSP = on
        UserDefaults.standard.set(on, forKey: "makeNSP")
    }

    func chooseKeys() {
        let panel = NSOpenPanel()
        panel.allowsOtherFileTypes = true
        panel.prompt = "Usar"
        panel.message = "O arquivo de chaves do seu console (prod.keys, feito pelo Lockpick_RCM). Ele é lido aqui e não sai do Mac."
        if panel.runModal() == .OK, let url = panel.url {
            keys = url
            UserDefaults.standard.set(url.path, forKey: "keysPath")
        }
    }

    func refreshCover() {
        guard let info else { cover = nil; return }
        cover = (try? engine.cover(port, info: info)).flatMap { NSImage(data: $0) }
    }

    func chooseCover() {
        guard let info else { return }
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.prompt = "Usar como capa"
        panel.message = "Uma imagem para o ícone do jogo no menu do Switch. Ela é cortada num quadrado."
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try engine.setCover(url, id: info.id)
            refreshCover()
            note("capa trocada: \(url.lastPathComponent)")
        } catch { failure = error.localizedDescription }
    }

    /// Sends the folder made in step 2 to the console, with its NSP if asked.
    func send() {
        guard let info, let root = packageFolder, !busy else { return }
        let engine = engine, port = port, install = installNSP && nsp != nil
        sent = []
        background("Procurando o Switch no USB", {
            try engine.send(root: root, info: info, port: port, install: install,
                            step: { text in DispatchQueue.main.async { self.activity = text; self.progress = nil } },
                            progress: { fraction in DispatchQueue.main.async { self.progress = fraction } })
        }) { report in
            self.sent = report
            report.forEach(self.note)
        }
    }

    // MARK: Larger textures

    func buildTextures() {
        guard let info, !busy, !playing else { return }
        let engine = engine, port = port
        background("Ampliando as texturas", {
            try engine.buildTextures(info: info, port: port,
                                     step: { text in DispatchQueue.main.async { self.activity = text } },
                                     progress: { fraction in DispatchQueue.main.async { self.progress = fraction } })
        }) { summary in
            self.textures = engine.textureState(info.id)
            self.note("texturas ampliadas: \(summary)")
            if self.packageFolder != nil { self.note("gere a pasta do Switch de novo para o pacote novo ir junto") }
        }
    }

    func chooseDump() {
        guard let info, !busy else { return }
        let panel = NSOpenPanel()
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = true
        panel.prompt = "Trazer"
        panel.message = "O textures.dump que o jogo gravou no cartão (pasta do jogo em switch/)"
        guard panel.runModal() == .OK else { return }
        do {
            for file in panel.urls { note("gravação de texturas trazida: \(try engine.importDump(file, id: info.id).lastPathComponent)") }
        } catch {
            failure = error.localizedDescription
        }
        textures = engine.textureState(info.id)
    }

    func fetchDump() {
        guard let info, !busy else { return }
        let engine = engine, port = port
        background("Procurando o Switch no USB", {
            try engine.fetchDump(info: info, port: port,
                                 step: { text in DispatchQueue.main.async { self.activity = text; self.progress = nil } },
                                 progress: { fraction in DispatchQueue.main.async { self.progress = fraction } })
        }) { line in
            self.textures = engine.textureState(info.id)
            self.note(line)
        }
    }

    func makePackage(in destination: URL) {
        guard let disc, let info, !busy else { return }
        let engine = engine, port = port, includeDisc = includeDisc, keys = nspKeys
        background("Montando a pasta do cartão", {
            try engine.package(disc, info: info, port: port, destination: destination, includeDisc: includeDisc, keys: keys,
                               step: { text in DispatchQueue.main.async { self.activity = text; self.progress = nil; self.note(text) } },
                               progress: { fraction in DispatchQueue.main.async { self.progress = fraction } })
        }) { result in
            self.stats = result.stats
            self.packageFolder = result.root
            self.nsp = result.nsp?.nsp
            self.sent = []
            self.note("pasta pronta: \(result.root.path)")
            if let made = result.nsp { self.note("NSP: \(made.nsp.lastPathComponent)") }
        }
    }

    func choosePackageFolder() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.prompt = "Gerar aqui"
        panel.message = "Onde gravar a pasta que vai para o cartão do Switch"
        if panel.runModal() == .OK, let url = panel.url { makePackage(in: url) }
    }

    func chooseDisc() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = openExtensions.compactMap { UTType(filenameExtension: $0) }
        panel.allowsOtherFileTypes = true
        panel.prompt = "Abrir"
        panel.message = "Imagem do disco de GameCube (.iso, .gcm ou .rvz), ou um .zip ou .7z com ela dentro"
        if panel.runModal() == .OK, let url = panel.url { open(url) }
    }

    func play(windowed: Bool) {
        guard let disc, let info, !busy, !playing else { return }
        let engine = engine, port = port
        background("Preparando o jogo", { try engine.prepareMacCache(disc, info: info, port: port) }) {
            self.start(disc, info: info, windowed: windowed)
        }
    }

    private func start(_ disc: URL, info: DiscInfo, windowed: Bool) {
        failure = nil
        do {
            let process = try engine.player(disc, info: info, port: port, windowed: windowed, recordTextures: recordTextures)
            let pipe = Pipe()
            process.standardOutput = pipe
            process.standardError = pipe
            pipe.fileHandleForReading.readabilityHandler = { handle in
                let text = String(decoding: handle.availableData, as: UTF8.self)
                let lines = text.split(whereSeparator: { $0 == "\n" || $0 == "\r" }).map(String.init)
                if !lines.isEmpty { DispatchQueue.main.async { lines.forEach(self.note) } }
            }
            process.terminationHandler = { finished in
                pipe.fileHandleForReading.readabilityHandler = nil
                DispatchQueue.main.async {
                    self.playing = false
                    self.player = nil
                    self.textures = self.engine.textureState(info.id)
                    let status = finished.terminationStatus
                    self.note("jogo fechado (saída \(status))")
                    if status != 0 && finished.terminationReason == .uncaughtSignal {
                        self.failure = "O jogo parou com um erro. O registro abaixo mostra as últimas linhas."
                        self.showLog = true
                    }
                }
            }
            try process.run()
            player = process
            playing = true
            note("jogo aberto no Mac com \(port.name)")
        } catch {
            failure = error.localizedDescription
        }
    }

    func stop() { player?.terminate() }
}

// MARK: Views

struct Pill: View {
    let text: String
    let color: Color
    var body: some View {
        Text(text)
            .font(.caption.weight(.semibold))
            .padding(.horizontal, 9)
            .padding(.vertical, 3)
            .foregroundStyle(color)
            .background(color.opacity(0.16), in: Capsule())
    }
}

struct Card<Content: View>: View {
    let number: Int
    let title: String
    @ViewBuilder var content: Content
    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            Text("\(number)")
                .font(.system(size: 13, weight: .bold, design: .rounded))
                .frame(width: 24, height: 24)
                .foregroundStyle(.white)
                .background(Color.accentColor, in: Circle())
            VStack(alignment: .leading, spacing: 8) {
                Text(title).font(.headline)
                content
            }
            Spacer(minLength: 0)
        }
        .padding(16)
        .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Color.primary.opacity(0.08)))
    }
}

struct DropZone: View {
    @EnvironmentObject var model: Model
    @State private var over = false
    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: "opticaldisc")
                .font(.system(size: 46, weight: .light))
                .foregroundStyle(over ? Color.accentColor : .secondary)
            Text("Arraste aqui a imagem do disco de GameCube")
                .font(.title3.weight(.semibold))
            Text("Arquivos .iso, .gcm ou .rvz, soltos ou dentro de um .zip ou .7z. A imagem é lida no seu Mac e não sai dele.")
                .font(.callout)
                .foregroundStyle(.secondary)
            Button("Escolher arquivo…") { model.chooseDisc() }
                .controlSize(.large)
                .padding(.top, 4)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(RoundedRectangle(cornerRadius: 16).fill(Color(nsColor: .controlBackgroundColor)))
        .overlay(RoundedRectangle(cornerRadius: 16)
            .strokeBorder(over ? Color.accentColor : Color.primary.opacity(0.18), style: StrokeStyle(lineWidth: 2, dash: [7, 6])))
        .onDrop(of: [.fileURL], isTargeted: $over) { providers in
            guard let provider = providers.first else { return false }
            _ = provider.loadObject(ofClass: URL.self) { url, _ in
                if let url { DispatchQueue.main.async { model.open(url) } }
            }
            return true
        }
    }
}

struct GameHeader: View {
    @EnvironmentObject var model: Model
    let info: DiscInfo
    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            Image(systemName: "opticaldisc.fill")
                .font(.system(size: 34))
                .foregroundStyle(Color.accentColor)
            VStack(alignment: .leading, spacing: 6) {
                Text(info.name.isEmpty ? info.id : info.name)
                    .font(.title2.weight(.semibold))
                HStack(spacing: 8) {
                    Pill(text: info.id, color: .secondary)
                    Pill(text: "revisão \(info.revision)", color: .secondary)
                    if model.port.isGeneric {
                        Pill(text: "experimental", color: .orange)
                    } else {
                        Pill(text: "port pronto: \(model.port.name)", color: .green)
                    }
                }
                Text(status)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
            Button("Trocar disco") { model.close() }
                .disabled(model.busy || model.playing)
        }
    }

    var status: String {
        let port = model.port
        if port.isGeneric {
            return "Este jogo ainda não tem port próprio. O app usa o runner genérico: a tradução pode funcionar, parar num ponto que o registro mostra, ou o jogo pode abrir com defeitos."
        }
        if let revision = port.revision, revision != info.revision {
            return "\(port.name) foi feito e testado com a revisão \(revision) do disco. Com esta revisão a tradução funciona, mas os ajustes próprios do port (como a imagem 16:9) podem não entrar."
        }
        return "\(port.name) já rodou este disco no Switch 1 e no Mac."
    }
}

struct Steps: View {
    @EnvironmentObject var model: Model
    var body: some View {
        VStack(spacing: 12) {
            Card(number: 1, title: "Recompilar") {
                Text("Traduz o código PowerPC do jogo para ARM64, o processador do Switch.")
                    .font(.callout).foregroundStyle(.secondary)
                if let stats = model.stats {
                    Label("\(countText(stats.functions)) funções traduzidas, \(sizeText(stats.codeBytes)) de código ARM64, em \(String(format: "%.1f", stats.seconds).replacingOccurrences(of: ".", with: ",")) s",
                          systemImage: "checkmark.circle.fill")
                        .font(.callout)
                        .foregroundStyle(.green)
                }
                if model.port.isGeneric {
                    Toggle("Tradução exata (último recurso: código um terço maior e mais lento)",
                           isOn: Binding(get: { model.exact }, set: { model.setExact($0) }))
                        .font(.callout)
                        .disabled(!model.ready)
                }
                Button(model.stats == nil ? "Recompilar" : "Recompilar de novo") { model.recompile() }
                    .disabled(!model.ready)
            }
            Card(number: 2, title: "Gerar a pasta do Switch") {
                Text("Monta a pasta que vai para o cartão: o programa do Switch, o código já traduzido, os controles e os guias.")
                    .font(.callout).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                if model.missing.nro {
                    Label("Este app foi montado sem o programa do Switch deste runner.", systemImage: "exclamationmark.triangle.fill")
                        .font(.callout).foregroundStyle(.orange)
                }
                Toggle("Copiar também a imagem do disco para a pasta", isOn: $model.includeDisc)
                    .font(.callout)
                Toggle("Gerar o NSP (o ícone do jogo no menu do Switch)", isOn: Binding(get: { model.makeNSP }, set: { model.setMakeNSP($0) }))
                    .font(.callout)
                    .disabled(!model.engine.canMakeNSP)
                if !model.engine.canMakeNSP {
                    Label("Este app foi montado sem as ferramentas do NSP.", systemImage: "exclamationmark.triangle.fill")
                        .font(.callout).foregroundStyle(.orange)
                } else if model.makeNSP {
                    HStack(alignment: .top, spacing: 12) {
                        if let cover = model.cover {
                            Image(nsImage: cover).resizable().interpolation(.high)
                                .frame(width: 72, height: 72)
                                .clipShape(RoundedRectangle(cornerRadius: 10))
                        }
                        VStack(alignment: .leading, spacing: 6) {
                            HStack {
                                Button("Trocar capa…") { model.chooseCover() }.disabled(!model.ready)
                                Button(model.keys == nil ? "Escolher chaves…" : "Trocar chaves…") { model.chooseKeys() }
                            }
                            if let keys = model.keys, FileManager.default.fileExists(atPath: keys.path) {
                                Text("Chaves do console (padrão deste Mac): \(keys.path.replacingOccurrences(of: NSHomeDirectory(), with: "~")). São só lidas: não entram no app nem na pasta. \"Trocar chaves…\" usa outras.")
                                    .font(.caption).foregroundStyle(.secondary)
                                    .fixedSize(horizontal: false, vertical: true)
                            } else {
                                Label("O NSP precisa do prod.keys do seu Switch. Sem ele a pasta sai sem o NSP.", systemImage: "key.fill")
                                    .font(.caption).foregroundStyle(.orange)
                            }
                        }
                    }
                }
                if let folder = model.packageFolder {
                    Label(model.nsp == nil ? "Pronta: copie a pasta \"switch\" de dentro dela para a raiz do cartão."
                                           : "Pronta, com o NSP ao lado da pasta \"switch\".", systemImage: "checkmark.circle.fill")
                        .font(.callout).foregroundStyle(.green)
                    Text(folder.path)
                        .font(.caption.monospaced())
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                        .truncationMode(.middle)
                        .textSelection(.enabled)
                }
                HStack {
                    Button("Gerar pasta…") { model.choosePackageFolder() }
                        .keyboardShortcut(.defaultAction)
                        .disabled(!model.ready || model.missing.nro)
                    if let folder = model.packageFolder {
                        Button("Mostrar no Finder") { NSWorkspace.shared.activateFileViewerSelecting([folder]) }
                    }
                }
            }
            Card(number: 3, title: "Enviar ao Switch") {
                Text("Manda a pasta para o cartão pelo cabo USB. No console, abra o DBI e escolha \"Run MTP responder\". Saves e configurações do cartão não são tocados.")
                    .font(.callout).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                if model.nsp != nil {
                    Toggle("Instalar também o NSP pelo DBI", isOn: $model.installNSP)
                        .font(.callout)
                }
                if !model.sent.isEmpty {
                    Label("Enviado e conferido.", systemImage: "checkmark.circle.fill")
                        .font(.callout).foregroundStyle(.green)
                    Text(model.sent.joined(separator: "\n"))
                        .font(.caption.monospaced())
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Button("Enviar ao Switch") { model.send() }
                    .disabled(!model.ready || model.packageFolder == nil)
                if model.packageFolder == nil {
                    Text("Gere a pasta no passo 2 primeiro.").font(.caption).foregroundStyle(.secondary)
                }
            }
            Card(number: 4, title: "Testar no Mac") {
                Text("Abre o jogo neste Mac com o mesmo runner. Aqui os gráficos são desenhados pelo processador, então o jogo roda mais devagar do que no Switch.")
                    .font(.callout).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                HStack {
                    Button("Jogar em janela") { model.play(windowed: true) }
                        .disabled(!model.ready || model.playing || model.missing.mac)
                    Button("Tela cheia") { model.play(windowed: false) }
                        .disabled(!model.ready || model.playing || model.missing.mac)
                    if model.playing {
                        Button("Fechar o jogo") { model.stop() }
                    }
                }
                Toggle("Gravar as texturas que o jogo mostrar (para o passo 5)", isOn: $model.recordTextures)
                    .disabled(model.playing)
            }
            Card(number: 5, title: "Texturas ampliadas (upscale)") {
                Text("Amplia por IA, neste Mac, as texturas que o jogo mostrou: interface em 4x, cenário, roupas e objetos em 2x. O jogo só troca uma textura que já foi gravada, então quanto mais do jogo for jogado com a gravação ligada, mais o pacote cobre. A resolução interna maior e o filtro anisotrópico não dependem deste passo: já vão em todo jogo.")
                    .font(.callout).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Text(model.texturesLine)
                    .font(.callout)
                    .fixedSize(horizontal: false, vertical: true)
                HStack {
                    Button("Ampliar e montar o pacote") { model.buildTextures() }
                        .disabled(!model.ready || model.playing || model.textures.recordings == 0)
                    Button("Buscar gravação no Switch") { model.fetchDump() }
                        .disabled(!model.ready)
                    Button("Trazer arquivo…") { model.chooseDump() }
                        .disabled(!model.ready)
                }
                Text("No Switch a gravação liga com \"texture_dump = 1\" no settings.ini da pasta do jogo. O pacote pronto entra na pasta do passo 2: gere a pasta de novo depois de montar.")
                    .font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

struct StatusBar: View {
    @EnvironmentObject var model: Model
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if model.busy {
                HStack(spacing: 10) {
                    if let progress = model.progress {
                        ProgressView(value: progress).frame(maxWidth: 260)
                    } else {
                        ProgressView().controlSize(.small)
                    }
                    Text(model.activity + "…").font(.callout)
                }
            }
            if let failure = model.failure {
                Label(failure, systemImage: "xmark.octagon.fill")
                    .font(.callout)
                    .foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
            }
            DisclosureGroup("Registro", isExpanded: $model.showLog) {
                ScrollViewReader { proxy in
                    ScrollView {
                        Text(model.log.suffix(200).joined(separator: "\n"))
                            .font(.caption.monospaced())
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .textSelection(.enabled)
                            .padding(8)
                            .id("end")
                    }
                    .frame(height: 130)
                    .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 8))
                    .onChange(of: model.log.count) { _ in proxy.scrollTo("end", anchor: .bottom) }
                }
            }
            .font(.callout)
        }
    }
}

struct ContentView: View {
    @EnvironmentObject var model: Model
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            if let info = model.info {
                GameHeader(info: info)
                ScrollView { Steps() }
            } else {
                VStack(alignment: .leading, spacing: 4) {
                    Text("GC Recomp NX").font(.largeTitle.weight(.bold))
                    Text("Recompila um jogo de GameCube do seu disco para o Nintendo Switch.")
                        .font(.title3).foregroundStyle(.secondary)
                }
                DropZone()
            }
            StatusBar()
        }
        .padding(22)
        .frame(minWidth: 720, minHeight: 640)
    }
}

struct RecompApp: App {
    @StateObject private var model = Model()
    var body: some Scene {
        WindowGroup("GC Recomp NX") {
            ContentView()
                .environmentObject(model)
                .onOpenURL { model.open($0) }
        }
        .windowResizability(.contentMinSize)
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("Abrir disco…") { model.chooseDisc() }.keyboardShortcut("o")
            }
        }
    }
}

// MARK: Without the window

/// The same steps from a terminal, for tests:
///   --info DISC | --recompile DISC | --package DISC FOLDER [--no-disc]
///   --play DISC [--record-textures] [runner options...] | --snapshot PNG [DISC]
///   --textures DISC [--import DUMP]      builds the game's textures.hdpack from its recordings
@MainActor
enum CommandLineRun {
    static func run(_ arguments: [String]) -> Int32 {
        let engine = Engine()
        func fail(_ text: String) -> Int32 {
            FileHandle.standardError.write(Data((text + "\n").utf8))
            return 1
        }
        guard arguments.count >= 2 else { return fail("usage: --info|--recompile|--package|--play|--textures|--snapshot ...") }
        let command = arguments[0], given = URL(fileURLWithPath: arguments[1])
        do {
            switch command {
            case "--snapshot":
                let disc = arguments.count > 2 && !arguments[2].hasPrefix("--") ? try engine.disc(from: URL(fileURLWithPath: arguments[2])) : nil
                return snapshot(to: given, disc: disc, packaged: arguments.contains("--packaged"))
            case "--info", "--recompile", "--package", "--play", "--textures":
                // A compressed file is taken apart first, as the window does.
                let first = try engine.disc(from: given)
                if first != given { print("image \(first.path)") }
                let info = try engine.info(first)
                let port = Port.matching(info.id)
                let missing = engine.missing(port)
                print("disc \(info.id) revision \(info.revision) \"\(info.name)\" executable \(info.executableBytes) bytes")
                print("runner \(port.name) (\(port.key))\(missing.mac ? ", no Mac program" : "")\(missing.nro ? ", no NRO" : "")")
                if engine.retireGeneratedConfig(info, port: port) { print("game.cfg from an earlier version removed: the analysis finds those functions") }
                let exact = engine.exact(port, id: info.id)
                if port.isGeneric {
                    let found = try engine.analysis(first)
                    print("analysis \(found.functions) functions recovered, globals in \(found.shared.isEmpty ? "no register" : found.shared.joined(separator: ",")), \(found.handWritten) functions of hand-written assembly")
                    print("translation \(exact ? "exact" : "automatic")")
                    if let learned = engine.learned(info.id) { print("learned \(learned.path)") }
                }
                let state = engine.textureState(info.id)
                print("textures \(state.recordings) recordings, \(state.recordedBytes) bytes; pack \(state.packBytes.map { "\($0) bytes" } ?? "none")")
                if command == "--info" { return 0 }
                if command == "--textures" {
                    if let at = arguments.firstIndex(of: "--import"), at + 1 < arguments.count {
                        print("imported \(try engine.importDump(URL(fileURLWithPath: arguments[at + 1]), id: info.id).lastPathComponent)")
                    }
                    let summary = try engine.buildTextures(info: info, port: port, step: { print("step: \($0)") }, progress: { _ in })
                    print("pack \(try engine.texturePack(info.id).path)")
                    print(summary)
                    return 0
                }
                if command == "--recompile" {
                    let cache = try engine.gameFolder(info.id).appendingPathComponent("switch-cache", isDirectory: true)
                    let stats = try engine.translate(first, config: try engine.config(port, id: info.id), cache: cache, forSwitch: true,
                                                     exact: exact, auto: port.isGeneric,
                                                     learned: port.isGeneric ? engine.learned(info.id) : nil) { _ in }
                    print("translated \(stats.functions) functions, \(stats.codeBytes) bytes of code, \(stats.fileBytes) bytes, for \(stats.host), in \(stats.seconds) s")
                    return 0
                }
                if command == "--package" {
                    guard arguments.count >= 3 else { return fail("--package DISC FOLDER [--no-disc] [--keys PROD.KEYS] [--cover IMAGE] [--send [--install]]") }
                    func value(_ flag: String) -> URL? {
                        guard let at = arguments.firstIndex(of: flag), at + 1 < arguments.count else { return nil }
                        return URL(fileURLWithPath: arguments[at + 1])
                    }
                    if let cover = value("--cover") { try engine.setCover(cover, id: info.id) }
                    let result = try engine.package(first, info: info, port: port, destination: URL(fileURLWithPath: arguments[2]),
                                                    includeDisc: !arguments.contains("--no-disc"), keys: value("--keys"),
                                                    step: { print("step: \($0)") }, progress: { _ in })
                    print("translated \(result.stats.functions) functions, \(result.stats.fileBytes) bytes, for \(result.stats.host)")
                    print("folder \(result.root.path)")
                    if let made = result.nsp { print("nsp \(made.nsp.lastPathComponent) title \(made.titleID) \"\(made.title)\"") }
                    if arguments.contains("--send") {
                        let report = try engine.send(root: result.root, info: info, port: port,
                                                     install: arguments.contains("--install") && result.nsp != nil,
                                                     step: { print("step: \($0)") }, progress: { _ in })
                        report.forEach { print("sent: \($0)") }
                    }
                    return 0
                }
                try engine.prepareMacCache(first, info: info, port: port)
                let process = try engine.player(first, info: info, port: port, windowed: true,
                                                recordTextures: arguments.contains("--record-textures"),
                                                extra: arguments.dropFirst(2).filter { $0 != "--record-textures" })
                try process.run()
                process.waitUntilExit()
                return process.terminationStatus
            default:
                return fail("unknown command \(command)")
            }
        } catch {
            return fail(error.localizedDescription)
        }
    }

    /// The window's content drawn into a PNG, without showing a window.
    static func snapshot(to file: URL, disc: URL?, packaged: Bool) -> Int32 {
        _ = NSApplication.shared
        let model = Model()
        if let disc, let info = try? model.engine.info(disc) {
            model.disc = disc
            model.info = info
            model.port = Port.matching(info.id)
            model.exact = model.engine.exact(model.port, id: info.id)
            model.textures = model.engine.textureState(info.id)
            model.refreshCover()
            if packaged {
                let cache = FileManager.default.temporaryDirectory.appendingPathComponent("gc-recomp-nx-snapshot", isDirectory: true)
                model.stats = try? model.engine.translate(disc, config: try? model.engine.config(model.port, id: info.id), cache: cache,
                                                           forSwitch: true, exact: model.exact, auto: model.port.isGeneric) { _ in }
                model.packageFolder = URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Desktop/\(model.port.name) (\(info.id))")
            }
        }
        let size = NSSize(width: 760, height: CommandLine.arguments.contains("--tall") ? 1500 : 680)
        let view = NSHostingView(rootView: ContentView().environmentObject(model).frame(width: size.width, height: size.height))
        view.frame = NSRect(origin: .zero, size: size)
        let window = NSWindow(contentRect: view.frame, styleMask: [.titled], backing: .buffered, defer: false)
        window.contentView = view
        view.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.4))
        guard let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return 1 }
        view.cacheDisplay(in: view.bounds, to: bitmap)
        guard let png = bitmap.representation(using: .png, properties: [:]) else { return 1 }
        do { try png.write(to: file) } catch { return 1 }
        print("snapshot \(file.path)")
        return 0
    }
}

@main
enum Main {
    @MainActor
    static func main() {
        let arguments = Array(CommandLine.arguments.dropFirst())
        let commands: Set<String> = ["--info", "--recompile", "--package", "--play", "--textures", "--snapshot"]
        if let first = arguments.first, commands.contains(first) { exit(CommandLineRun.run(arguments)) }
        RecompApp.main()
    }
}
