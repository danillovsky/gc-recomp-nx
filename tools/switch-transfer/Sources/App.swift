// Switch Transfer: the Nintendo Switch's storage over USB (MTP), for DBI's "Run MTP responder".
// Tab "Cartão SD": browse the card, drop files from the Finder to send them, download, rename,
// delete. Tab "Instalar jogos": a queue of game files sent to DBI's install storage.
import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct LocalEntry: Identifiable, Hashable {
    let url: URL
    let isFolder: Bool
    let size: UInt64
    var id: URL { url }
    var name: String { url.lastPathComponent }
}

/// A game file waiting in the install tab.
struct InstallItem: Identifiable, Hashable {
    enum State: Hashable { case waiting, installing, done, failed(String) }
    let url: URL
    let size: UInt64
    var state: State = .waiting
    var sent: UInt64 = 0
    var id: URL { url }
    var name: String { url.lastPathComponent }
}
let gameExtensions: Set<String> = ["nsp", "nsz", "xci", "xcz"]

func sizeText(_ bytes: UInt64) -> String {
    ByteCountFormatter.string(fromByteCount: Int64(min(bytes, UInt64(Int64.max))), countStyle: .file)
}

@MainActor
final class Model: ObservableObject {
    // Mac side
    @Published var localFolder: URL
    @Published var localItems: [LocalEntry] = []
    @Published var localSelection = Set<URL>()
    // Switch side
    @Published var deviceName = ""
    @Published var storages: [RemoteEntry] = []
    @Published var storage: RemoteEntry?
    @Published var path: [RemoteEntry] = []          // folders below the storage's root
    @Published var remoteItems: [RemoteEntry] = []
    @Published var remoteSelection = Set<String>()
    // Activity
    @Published var busy = false
    @Published var status = "Desconectado. No Switch, abra o DBI em \"Run MTP responder\" e ligue o cabo USB."
    @Published var progressFile = ""
    @Published var progressDone: UInt64 = 0
    @Published var progressTotal: UInt64 = 0
    // Install tab
    @Published var installQueue: [InstallItem] = []
    @Published var installSelection = Set<URL>()
    @Published var installTargetID = ""

    private var store: MTPStore?
    private let queue = DispatchQueue(label: "switch-transfer.mtp")
    var connected: Bool { store != nil }
    var currentFolder: RemoteEntry? { path.last ?? storage }
    var installStorage: Bool { storage?.name.localizedCaseInsensitiveContains("install") ?? false }

    /// The Azkaban NX package beside this app (Azkaban NX/Switch Transfer.app and Azkaban NX/Switch).
    var packageFolder: URL? {
        let base = Bundle.main.bundleURL.deletingLastPathComponent()
        let folder = base.appendingPathComponent("Switch/switch/azkaban-nx")
        return FileManager.default.fileExists(atPath: folder.path) ? folder : nil
    }
    var packageNSPs: [URL] {
        let switchFolder = Bundle.main.bundleURL.deletingLastPathComponent().appendingPathComponent("Switch")
        let items = (try? FileManager.default.contentsOfDirectory(at: switchFolder, includingPropertiesForKeys: nil)) ?? []
        return items.filter { $0.pathExtension.lowercased() == "nsp" }
    }

    init() {
        let start = Bundle.main.bundleURL.deletingLastPathComponent().appendingPathComponent("Switch")
        localFolder = FileManager.default.fileExists(atPath: start.path) ? start : FileManager.default.homeDirectoryForCurrentUser
        reloadLocal()
    }

    // MARK: Mac side

    func reloadLocal() {
        let keys: [URLResourceKey] = [.isDirectoryKey, .fileSizeKey]
        let urls = (try? FileManager.default.contentsOfDirectory(at: localFolder, includingPropertiesForKeys: keys,
                                                                  options: [.skipsHiddenFiles])) ?? []
        localItems = urls.map { url in
            let values = try? url.resourceValues(forKeys: Set(keys))
            return LocalEntry(url: url, isFolder: values?.isDirectory ?? false, size: UInt64(values?.fileSize ?? 0))
        }.sorted { ($0.isFolder ? 0 : 1, $0.name.lowercased()) < ($1.isFolder ? 0 : 1, $1.name.lowercased()) }
        localSelection = localSelection.filter { url in localItems.contains { $0.url == url } }
    }

    func openLocal(_ entry: LocalEntry) {
        if entry.isFolder { localFolder = entry.url; localSelection = []; reloadLocal() }
        else { NSWorkspace.shared.open(entry.url) }
    }

    func localUp() {
        localFolder = localFolder.deletingLastPathComponent()
        localSelection = []
        reloadLocal()
    }

    func chooseLocalFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.directoryURL = localFolder
        if panel.runModal() == .OK, let url = panel.url { localFolder = url; localSelection = []; reloadLocal() }
    }

    // MARK: Switch side

    /// Runs blocking MTP work off the main thread; errors land in the status line.
    private func work(_ message: String, _ job: @escaping (MTPStore) throws -> Void, then: @escaping @MainActor () -> Void = {}) {
        guard let store = store, !busy else { return }
        busy = true
        status = message
        queue.async {
            var failure: String?
            var dropped = false
            do { try job(store) } catch {
                failure = error.localizedDescription
                dropped = !(error is TransferError)   // the USB pipe failed, not the device's answer
            }
            DispatchQueue.main.async {
                self.busy = false
                self.progressTotal = 0
                if dropped {
                    self.disconnect()
                    self.status = "A conexão USB caiu (\(failure ?? "")). Confira o DBI em \"Run MTP responder\" e clique em Conectar."
                    return
                }
                if let failure = failure { self.status = "Erro: \(failure)" } else { self.status = "Pronto." }
                then()
            }
        }
    }

    private func reporter() -> Progress {
        var last = Date.distantPast
        return { file, done, total in
            let now = Date()
            guard done == total || now.timeIntervalSince(last) > 0.1 else { return }
            last = now
            DispatchQueue.main.async {
                self.progressFile = file
                self.progressDone = done
                self.progressTotal = total
            }
        }
    }

    func connect() {
        guard !busy else { return }
        busy = true
        status = "Conectando ao Switch (fechando a Captura de Imagem e o Android File Transfer no USB)…"
        queue.async {
            let result: Result<(MTPStore, [RemoteEntry]), Error> = Result {
                let store = try MTPStore(releasing: true)
                return (store, try store.roots())
            }
            DispatchQueue.main.async {
                self.busy = false
                switch result {
                case .success(let (store, roots)):
                    self.store = store
                    self.deviceName = store.title
                    self.storages = roots
                    self.storage = roots.first
                    self.path = []
                    self.status = "Conectado a \(store.title)."
                    self.reloadRemote()
                case .failure(let error):
                    self.status = "Erro: \(error.localizedDescription)"
                }
            }
        }
    }

    func disconnect() {
        let store = self.store
        self.store = nil
        queue.async { store?.close() }
        storages = []; storage = nil; path = []; remoteItems = []; remoteSelection = []; deviceName = ""
        status = "Desconectado."
    }

    func reloadRemote() {
        guard let folder = currentFolder else { remoteItems = []; return }
        var items: [RemoteEntry] = []
        work("Lendo \(folder.name)…", { store in items = try store.list(folder) }) {
            self.remoteItems = items
            self.remoteSelection = self.remoteSelection.filter { id in items.contains { $0.id == id } }
        }
    }

    func selectStorage(_ entry: RemoteEntry) {
        storage = entry
        path = []
        remoteSelection = []
        reloadRemote()
    }

    func openRemote(_ entry: RemoteEntry) {
        guard entry.isFolder else { return }
        path.append(entry)
        remoteSelection = []
        reloadRemote()
    }

    func remoteUp() {
        guard !path.isEmpty else { return }
        path.removeLast()
        remoteSelection = []
        reloadRemote()
    }

    func remoteGo(to index: Int) {
        path = Array(path.prefix(index))
        remoteSelection = []
        reloadRemote()
    }

    /// Names in `urls` that already exist in the current Switch folder (they would be replaced).
    func conflicts(_ urls: [URL]) -> [String] {
        urls.map(\.lastPathComponent).filter { name in remoteItems.contains { $0.name == name } }
    }

    func upload(_ urls: [URL]) {
        guard let folder = currentFolder, !urls.isEmpty else { return }
        let report = reporter()
        work("Enviando \(urls.count) item(ns) para \(folder.name)…", { store in
            for url in urls { try store.uploadItem(url, into: folder, progress: report) }
        }) { self.reloadRemote() }
    }

    func download() {
        let entries = remoteItems.filter { remoteSelection.contains($0.id) }
        guard !entries.isEmpty else { return }
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.prompt = "Baixar aqui"
        panel.message = "Onde salvar \(entries.count == 1 ? entries[0].name : "\(entries.count) itens") no Mac?"
        panel.directoryURL = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first
        guard panel.runModal() == .OK, let target = panel.url else { return }
        localFolder = target
        let report = reporter()
        work("Baixando \(entries.count) item(ns) para \(target.lastPathComponent)…", { store in
            for entry in entries { try store.downloadItem(entry, into: target, progress: report) }
        }) { NSWorkspace.shared.activateFileViewerSelecting(entries.map { target.appendingPathComponent($0.name) }) }
    }

    func makeFolder(_ name: String) {
        guard let folder = currentFolder, !name.isEmpty else { return }
        work("Criando \(name)…", { store in _ = try store.makeFolder(named: name, in: folder) }) { self.reloadRemote() }
    }

    func rename(_ entry: RemoteEntry, to name: String) {
        guard !name.isEmpty, name != entry.name else { return }
        work("Renomeando \(entry.name)…", { store in try store.rename(entry, to: name) }) { self.reloadRemote() }
    }

    func deleteSelected() {
        let entries = remoteItems.filter { remoteSelection.contains($0.id) }
        work("Apagando \(entries.count) item(ns)…", { store in
            for entry in entries { try store.deleteItem(entry) }
        }) { self.remoteSelection = []; self.reloadRemote() }
    }

    /// Sends Azkaban NX/Switch/switch/azkaban-nx into switch/ on the SD card.
    func sendPackage() {
        guard let package = packageFolder,
              let sd = storages.first(where: { $0.name.localizedCaseInsensitiveContains("SD Card")
                                               && !$0.name.localizedCaseInsensitiveContains("install") }) else {
            status = "Erro: não achei o pacote (pasta Switch ao lado do app) ou o armazenamento \"SD Card\"."
            return
        }
        let report = reporter()
        work("Enviando o pacote Azkaban NX para sdmc:/switch/azkaban-nx…", { store in
            let root = try store.list(sd)
            let switchFolder = try root.first { $0.isFolder && $0.name.lowercased() == "switch" }
                ?? store.makeFolder(named: "switch", in: sd)
            try store.uploadItem(package, into: switchFolder, progress: report)
        }) {
            self.selectStorage(sd)
        }
    }

    // MARK: Install tab

    /// DBI's install storages ("SD Card install", "NAND install"): files sent there are installed.
    var installTargets: [RemoteEntry] { storages.filter { $0.name.localizedCaseInsensitiveContains("install") } }
    var installTarget: RemoteEntry? {
        installTargets.first { $0.id == installTargetID } ?? installTargets.first { $0.name.localizedCaseInsensitiveContains("SD") }
            ?? installTargets.first
    }

    func addGames(_ urls: [URL]) {
        for url in urls where gameExtensions.contains(url.pathExtension.lowercased()) && !installQueue.contains(where: { $0.url == url }) {
            let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize).flatMap { $0 } ?? 0
            installQueue.append(InstallItem(url: url, size: UInt64(size)))
        }
    }

    func chooseGames() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        panel.allowedContentTypes = gameExtensions.compactMap { UTType(filenameExtension: $0) }
        panel.directoryURL = localFolder
        if panel.runModal() == .OK { addGames(panel.urls) }
    }

    func removeGames() {
        installQueue.removeAll { installSelection.contains($0.url) && $0.state != .installing }
        installSelection = []
    }

    func clearFinished() { installQueue.removeAll { $0.state == .done } }

    /// Sends every waiting game, one after another, to the chosen install storage.
    func installAll() {
        guard let target = installTarget else {
            status = "Erro: o DBI não mostrou um armazenamento de instalação (\"SD Card install\")."
            return
        }
        let items = installQueue.filter { $0.state == .waiting || { if case .failed = $0.state { return true }; return false }($0) }
        guard !items.isEmpty else { return }
        work("Instalando \(items.count) jogo(s) em \(target.name)…", { store in
            for item in items {
                self.setInstall(item.url, .installing, sent: 0)
                var last = Date.distantPast
                do {
                    try store.upload(file: item.url, into: target) { _, done, total in
                        let now = Date()
                        guard done == total || now.timeIntervalSince(last) > 0.1 else { return }
                        last = now
                        self.setInstall(item.url, .installing, sent: done)
                    }
                    self.setInstall(item.url, .done, sent: item.size)
                } catch {
                    self.setInstall(item.url, .failed(error.localizedDescription), sent: 0)
                }
            }
        })
    }

    nonisolated private func setInstall(_ url: URL, _ state: InstallItem.State, sent: UInt64) {
        DispatchQueue.main.async {
            if let i = self.installQueue.firstIndex(where: { $0.url == url }) {
                self.installQueue[i].state = state
                self.installQueue[i].sent = sent
            }
        }
    }
}

// MARK: Views

struct RemotePane: View {
    @ObservedObject var model: Model
    @State private var newFolder = false
    @State private var folderName = ""
    @State private var renaming: RemoteEntry?
    @State private var newName = ""
    @State private var confirmDelete = false
    @State private var pendingUpload: [URL] = []
    @State private var confirmReplace = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Label(model.connected ? "Switch (\(model.deviceName))" : "Switch", systemImage: "gamecontroller").font(.headline)
                Spacer()
                Button { model.reloadRemote() } label: { Image(systemName: "arrow.clockwise") }
                    .help("Atualizar").disabled(!model.connected || model.busy)
            }
            if model.connected {
                Picker("Armazenamento", selection: Binding(get: { model.storage?.id ?? "" },
                                              set: { id in if let s = model.storages.first(where: { $0.id == id }) { model.selectStorage(s) } })) {
                    ForEach(model.storages) { s in Text(s.name).tag(s.id) }
                }
                .disabled(model.busy)
            }
            HStack(spacing: 2) {
                Button { model.remoteUp() } label: { Image(systemName: "chevron.up") }.disabled(model.path.isEmpty || model.busy)
                Button(model.storage?.name ?? "—") { model.remoteGo(to: 0) }.buttonStyle(.link).disabled(model.busy)
                ForEach(Array(model.path.enumerated()), id: \.offset) { index, folder in
                    Text("/").foregroundStyle(.secondary)
                    Button(folder.name) { model.remoteGo(to: index + 1) }.buttonStyle(.link).disabled(model.busy)
                }
                Spacer()
            }
            .font(.caption)
            Text("Arraste arquivos ou pastas do Finder para a lista para enviá-los a esta pasta.")
                .font(.caption).foregroundStyle(.secondary)
            if model.installStorage {
                Text("Arquivos .nsp, .nsz ou .xci enviados para cá são instalados pelo DBI.")
                    .font(.caption).foregroundStyle(.orange)
            }
            List(model.remoteItems, selection: $model.remoteSelection) { item in
                HStack {
                    Image(systemName: item.isFolder ? "folder.fill" : "doc").foregroundStyle(item.isFolder ? .blue : .secondary)
                    Text(item.name).lineLimit(1)
                    Spacer()
                    if !item.isFolder { Text(sizeText(item.size)).foregroundStyle(.secondary).monospacedDigit() }
                }
                .contentShape(Rectangle())
                .onTapGesture(count: 2) { if !model.busy { model.openRemote(item) } }
            }
            .listStyle(.inset(alternatesRowBackgrounds: true))
            .frame(maxHeight: .infinity)
            .overlay {
                if !model.connected {
                    VStack(spacing: 10) {
                        Image(systemName: "cable.connector").font(.system(size: 34)).foregroundStyle(.secondary)
                        Text("No Switch, abra o DBI e escolha \"Run MTP responder\".\nLigue o cabo USB e clique em Conectar.")
                            .multilineTextAlignment(.center).foregroundStyle(.secondary)
                        Button { model.connect() } label: { Label("Conectar", systemImage: "cable.connector").padding(.horizontal, 8) }
                            .controlSize(.large).buttonStyle(.borderedProminent).disabled(model.busy)
                    }
                } else if model.remoteItems.isEmpty && !model.busy {
                    Text("Pasta vazia. Arraste arquivos do Finder para cá.").foregroundStyle(.secondary)
                }
            }
            .onDrop(of: [.fileURL], isTargeted: nil) { providers in
                guard model.connected else { return false }
                var urls: [URL] = []
                let group = DispatchGroup()
                for provider in providers {
                    group.enter()
                    _ = provider.loadObject(ofClass: URL.self) { url, _ in
                        if let url = url { DispatchQueue.main.async { urls.append(url) } }
                        group.leave()
                    }
                }
                group.notify(queue: .main) { askUpload(urls) }
                return true
            }
            HStack(spacing: 8) {
                Button { chooseAndSend() } label: { Label("Enviar…", systemImage: "square.and.arrow.up") }
                Button { model.download() } label: { Label("Baixar…", systemImage: "square.and.arrow.down") }
                    .disabled(selected.isEmpty)
                Button { folderName = ""; newFolder = true } label: { Label("Nova pasta", systemImage: "folder.badge.plus") }
                Button {
                    if let item = selected.first { renaming = item; newName = item.name }
                } label: { Label("Renomear", systemImage: "pencil") }.disabled(selected.count != 1)
                Button(role: .destructive) { confirmDelete = true } label: { Label("Apagar", systemImage: "trash") }
                    .disabled(selected.isEmpty)
                Spacer()
            }
            .labelStyle(.titleAndIcon)
            .disabled(!model.connected || model.busy)
        }
        .padding(12)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .alert("Nova pasta", isPresented: $newFolder) {
            TextField("Nome", text: $folderName)
            Button("Criar") { model.makeFolder(folderName) }
            Button("Cancelar", role: .cancel) {}
        }
        .alert("Renomear", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
            TextField("Nome", text: $newName)
            Button("Renomear") { if let item = renaming { model.rename(item, to: newName) }; renaming = nil }
            Button("Cancelar", role: .cancel) { renaming = nil }
        }
        .alert("Apagar \(selected.count) item(ns) do Switch?", isPresented: $confirmDelete) {
            Button("Apagar", role: .destructive) { model.deleteSelected() }
            Button("Cancelar", role: .cancel) {}
        } message: {
            Text("\(selected.prefix(5).map(\.name).joined(separator: ", "))\(selected.count > 5 ? "…" : "")\n" +
                 "Pastas são apagadas com todo o conteúdo. Não há lixeira no cartão: não dá para desfazer.")
        }
        .alert("Substituir no Switch?", isPresented: $confirmReplace) {
            Button("Substituir", role: .destructive) { model.upload(pendingUpload) }
            Button("Cancelar", role: .cancel) {}
        } message: {
            Text("Já existem com o mesmo nome: \(model.conflicts(pendingUpload).joined(separator: ", ")). " +
                 "Arquivos iguais são substituídos e pastas recebem o conteúdo novo.")
        }
    }

    var selected: [RemoteEntry] { model.remoteItems.filter { model.remoteSelection.contains($0.id) } }

    func chooseAndSend() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = true
        panel.prompt = "Enviar"
        if panel.runModal() == .OK { askUpload(panel.urls) }
    }

    func askUpload(_ urls: [URL]) {
        pendingUpload = urls
        if model.conflicts(urls).isEmpty { model.upload(urls) } else { confirmReplace = true }
    }
}

struct InstallPane: View {
    @ObservedObject var model: Model
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Label("Instalar jogos", systemImage: "square.and.arrow.down.on.square").font(.headline)
                Spacer()
                if model.connected && !model.installTargets.isEmpty {
                    Picker("Destino", selection: Binding(get: { model.installTarget?.id ?? "" }, set: { model.installTargetID = $0 })) {
                        ForEach(model.installTargets) { s in Text(s.name).tag(s.id) }
                    }
                    .frame(maxWidth: 260)
                }
            }
            Text("Arraste arquivos .nsp, .nsz, .xci ou .xcz para a lista. O DBI instala cada um assim que termina de recebê-lo.")
                .font(.caption).foregroundStyle(.secondary)
            List(model.installQueue, selection: $model.installSelection) { item in
                HStack(spacing: 10) {
                    Image(systemName: icon(item.state)).foregroundStyle(color(item.state)).frame(width: 18)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(item.name).lineLimit(1).truncationMode(.middle)
                        switch item.state {
                        case .installing:
                            ProgressView(value: Double(item.sent), total: Double(max(item.size, 1)))
                            Text("\(sizeText(item.sent)) de \(sizeText(item.size))").font(.caption).foregroundStyle(.secondary)
                        case .failed(let message):
                            Text(message).font(.caption).foregroundStyle(.red).lineLimit(2)
                        case .done:
                            Text("Enviado ao DBI: \(sizeText(item.size))").font(.caption).foregroundStyle(.secondary)
                        case .waiting:
                            Text("Na fila: \(sizeText(item.size))").font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
                .padding(.vertical, 2)
            }
            .listStyle(.inset(alternatesRowBackgrounds: true))
            .frame(maxHeight: .infinity)
            .overlay {
                if model.installQueue.isEmpty {
                    VStack(spacing: 8) {
                        Image(systemName: "arrow.down.doc").font(.system(size: 34)).foregroundStyle(.secondary)
                        Text("Arraste os jogos para cá ou use Adicionar.").foregroundStyle(.secondary)
                    }
                }
            }
            .onDrop(of: [.fileURL], isTargeted: nil) { providers in
                for provider in providers {
                    _ = provider.loadObject(ofClass: URL.self) { url, _ in
                        if let url = url { DispatchQueue.main.async { model.addGames([url]) } }
                    }
                }
                return true
            }
            HStack {
                Button("Adicionar…") { model.chooseGames() }
                if !model.packageNSPs.isEmpty {
                    Button("Adicionar o .nsp do Azkaban NX") { model.addGames(model.packageNSPs) }
                }
                Button("Remover") { model.removeGames() }.disabled(model.installSelection.isEmpty || model.busy)
                Button("Limpar concluídos") { model.clearFinished() }
                Spacer()
                Button { model.installAll() } label: { Label("Instalar", systemImage: "arrow.down.circle.fill") }
                    .keyboardShortcut(.defaultAction)
                    .disabled(!model.connected || model.busy || model.installTarget == nil ||
                              !model.installQueue.contains { if case .done = $0.state { return false }; if case .installing = $0.state { return false }; return true })
            }
            if !model.connected {
                Text("Conecte o Switch (botão Conectar) para instalar.").font(.caption).foregroundStyle(.secondary)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    func icon(_ state: InstallItem.State) -> String {
        switch state {
        case .waiting: return "clock"
        case .installing: return "arrow.down.circle"
        case .done: return "checkmark.circle.fill"
        case .failed: return "exclamationmark.triangle.fill"
        }
    }
    func color(_ state: InstallItem.State) -> Color {
        switch state {
        case .waiting: return .secondary
        case .installing: return .blue
        case .done: return .green
        case .failed: return .red
        }
    }
}

struct ContentView: View {
    @StateObject private var model = Model()
    @State private var pendingUpload: [URL] = []
    @State private var confirmReplace = false
    @State private var confirmPackage = false

    var body: some View {
        VStack(spacing: 0) {
            TabView {
            RemotePane(model: model)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            .tabItem { Label("Cartão SD", systemImage: "sdcard") }
            InstallPane(model: model)
                .tabItem { Label("Instalar jogos", systemImage: "square.and.arrow.down.on.square") }
            }
            .padding(.top, 6)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            Divider()
            HStack(spacing: 10) {
                if model.busy && model.progressTotal > 0 {
                    ProgressView(value: Double(model.progressDone), total: Double(max(model.progressTotal, 1))).frame(width: 180)
                    Text("\(model.progressFile): \(sizeText(model.progressDone)) de \(sizeText(model.progressTotal))")
                        .lineLimit(1).truncationMode(.middle)
                } else {
                    if model.busy { ProgressView().controlSize(.small) }
                    Text(model.status).lineLimit(2)
                }
                Spacer()
            }
            .font(.callout)
            .padding(10)
        }
        .frame(minWidth: 640, minHeight: 520)
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                if model.connected {
                    Button("Desconectar") { model.disconnect() }.disabled(model.busy)
                } else {
                    Button { model.connect() } label: { Label("Conectar", systemImage: "cable.connector") }
                        .help("Conecta ao Switch pelo USB. Fecha a Captura de Imagem e o Android File Transfer, que prendem o aparelho.")
                        .disabled(model.busy)
                }
                Menu {
                    Button("Enviar pacote Azkaban NX para o cartão") { confirmPackage = true }
                        .disabled(model.packageFolder == nil)
                } label: { Label("Azkaban NX", systemImage: "shippingbox") }
                .disabled(!model.connected || model.busy)
            }
        }
        .labelStyle(.titleAndIcon)
        .alert("Substituir no Switch?", isPresented: $confirmReplace) {
            Button("Substituir", role: .destructive) { model.upload(pendingUpload) }
            Button("Cancelar", role: .cancel) {}
        } message: {
            Text("Já existem com o mesmo nome: \(model.conflicts(pendingUpload).joined(separator: ", ")). " +
                 "Arquivos iguais são substituídos e pastas recebem o conteúdo novo.")
        }
        .alert("Enviar o pacote Azkaban NX?", isPresented: $confirmPackage) {
            Button("Enviar") { model.sendPackage() }
            Button("Cancelar", role: .cancel) {}
        } message: {
            Text("Copia a pasta azkaban-nx (jogo, configuração, controles e imagem do disco, cerca de 1 GB) para " +
                 "sdmc:/switch/azkaban-nx. Arquivos que já existirem lá são substituídos.")
        }
    }
}

@main
struct SwitchTransferApp: App {
    var body: some Scene {
        WindowGroup("Switch Transfer") { ContentView() }
            .windowToolbarStyle(.unified)
            .defaultSize(width: 820, height: 680)
    }
}
