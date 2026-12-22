import AppKit
import Foundation
import ServiceManagement

@MainActor
final class CleanerModel: ObservableObject {
    struct Row: Identifiable {
        let target: Target
        var items: [Item] = []
        var selected: Bool
        var id: String { target.id }
        init(target: Target) {
            self.target = target
            self.selected = target.defaultSelected
        }
    }
    struct Info: Identifiable {
        let folder: InfoFolder
        var size: Int64 = 0
        var id: String { folder.id }
    }

    @Published var rows: [Row] = Catalog.targets.map { Row(target: $0) }
    @Published var infos: [Info] = Catalog.infoFolders.map { Info(folder: $0) }
    @Published var scanning = false
    @Published var cleaning = false
    @Published var message: String?
    @Published var freeBytes: Int64 = 0
    @Published var totalBytes: Int64 = 0
    @Published var days: Int {
        didSet { UserDefaults.standard.set(days, forKey: "days") }
    }

    // --- varredura de projetos ---
    @Published var projectRoots: [URL] = [] {
        didSet { UserDefaults.standard.set(projectRoots.map { $0.path }, forKey: "projectRoots") }
    }
    @Published var artifacts: [ProjectArtifact] = []
    @Published var kindSelected: [String: Bool] = Dictionary(
        uniqueKeysWithValues: ProjectScanner.kinds.map { ($0.id, $0.defaultSelected) })
    @Published var scanningProjects = false
    @Published var scannedOnce = false
    @Published var worktrees: [WorktreeInfo] = []
    @Published var worktreesSelected = true
    @Published var branchRepos: [RepoBranches] = []
    @Published var branchSelected: Set<URL> = []
    @Published var branchIncludeGone = false
    @Published var branchRunGC = false
    @Published var cleaningBranches = false
    /// Branches apagadas na última limpeza, para mostrar como recuperar.
    @Published var removedBranches: [RemovedBranch] = []

    // --- crescimento do disco e memória ---
    @Published var growth: [HistorySample] = []
    @Published var growers: [Grower] = []
    @Published var watcherInstalled = false
    @Published var dropAlert: String?
    @Published var memory = MemorySnapshot()
    @Published var pendingAction: MemoryAction?

    private var timer: Timer?
    /// Espaço livre medido na última hora, para avisar quando cai rápido.
    private var freeLog: [(date: Date, free: Int64)] = []

    init() {
        let saved = UserDefaults.standard.object(forKey: "days") as? Int
        days = saved ?? 7
        projectRoots = (UserDefaults.standard.stringArray(forKey: "projectRoots") ?? [])
            .map { URL(fileURLWithPath: $0) }
        refreshDisk()
        timer = Timer.scheduledTimer(withTimeInterval: 120, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.refreshDisk() }
        }
    }

    // MARK: - Espaço em disco

    var menuTitle: String { Self.format(freeBytes) }

    func refreshDisk() {
        let keys: Set<URLResourceKey> = [.volumeAvailableCapacityForImportantUsageKey,
                                         .volumeTotalCapacityKey]
        if let v = try? URL(fileURLWithPath: "/").resourceValues(forKeys: keys) {
            freeBytes = v.volumeAvailableCapacityForImportantUsage ?? 0
            totalBytes = Int64(v.volumeTotalCapacity ?? 0)
        }
        trackDrop()
    }

    /// Avisa se o espaço livre caiu 10 GB ou mais dentro da última hora.
    private func trackDrop() {
        let now = Date()
        freeLog.append((date: now, free: freeBytes))
        freeLog.removeAll { now.timeIntervalSince($0.date) > 3600 }
        var peak = freeBytes
        for entry in freeLog where entry.free > peak { peak = entry.free }
        let drop = peak - freeBytes
        if drop >= 10_000_000_000 {
            dropAlert = "O espaço livre caiu \(Self.format(drop)) na última hora."
        } else {
            dropAlert = nil
        }
    }

    static func format(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }

    // MARK: - O que pode ser removido

    func eligible(_ row: Row) -> [Item] {
        switch row.target.policy {
        case .always: return row.items
        case .fixed(let n): return older(row.items, than: n)
        case .global: return days == 0 ? row.items : older(row.items, than: days)
        }
    }

    private func older(_ items: [Item], than days: Int) -> [Item] {
        let cutoff = Date().addingTimeInterval(-Double(days) * 86_400)
        return items.filter { $0.lastActivity < cutoff }
    }

    func bytes(_ row: Row) -> Int64 { eligible(row).reduce(0) { $0 + $1.size } }

    /// Nome do app que precisa ser fechado antes, se estiver rodando.
    func blocker(_ row: Row) -> String? {
        guard let id = row.target.blockedByBundleID else { return nil }
        let running = !NSRunningApplication.runningApplications(withBundleIdentifier: id).isEmpty
        return running ? row.target.blockedByName : nil
    }

    /// Artefatos de projeto que entram na limpeza: tipo marcado e projeto parado
    /// há mais tempo que o filtro de idade.
    var eligibleArtifacts: [ProjectArtifact] {
        let cutoff = Date().addingTimeInterval(-Double(days) * 86_400)
        return artifacts.filter { artifact in
            guard kindSelected[artifact.kind] == true else { return false }
            return days == 0 || artifact.projectActivity < cutoff
        }
    }

    func artifacts(ofKind id: String) -> [ProjectArtifact] {
        artifacts.filter { $0.kind == id }
    }

    /// Quanto esse tipo liberaria agora, já com o filtro de idade aplicado.
    func bytes(ofKind id: String) -> Int64 {
        let cutoff = Date().addingTimeInterval(-Double(days) * 86_400)
        return artifacts
            .filter { $0.kind == id && (days == 0 || $0.projectActivity < cutoff) }
            .reduce(0) { $0 + $1.size }
    }

    /// Worktrees que passaram nas checagens de segurança e estão paradas além do filtro.
    /// No mínimo 1 dia, mesmo com "Qualquer idade": uma execução pode estar em andamento.
    var eligibleWorktrees: [WorktreeInfo] {
        let cutoff = Date().addingTimeInterval(-Double(max(days, 1)) * 86_400)
        return worktrees.filter { $0.keepReason == nil && $0.lastActivity < cutoff }
    }

    var keptWorktrees: Int { worktrees.count - eligibleWorktrees.count }

    var worktreeBytes: Int64 { eligibleWorktrees.reduce(0) { $0 + $1.size } }

    var selectedBytes: Int64 {
        rows.filter { $0.selected && blocker($0) == nil }.reduce(0) { $0 + bytes($1) }
            + eligibleArtifacts.reduce(0) { $0 + $1.size }
            + (worktreesSelected ? worktreeBytes : 0)
    }

    var hasSelection: Bool {
        rows.contains { $0.selected && blocker($0) == nil && ($0.target.command != nil || !eligible($0).isEmpty) }
            || !eligibleArtifacts.isEmpty
            || (worktreesSelected && !eligibleWorktrees.isEmpty)
    }

    // MARK: - Ações

    func scan() async {
        guard !scanning, !cleaning else { return }
        scanning = true
        let result = await DiskOps.scanAll(targets: Catalog.targets, infos: Catalog.infoFolders)
        for i in rows.indices { rows[i].items = result.items[rows[i].id] ?? [] }
        for i in infos.indices { infos[i].size = result.infoSizes[infos[i].id] ?? 0 }
        refreshDisk()
        scanning = false
    }

    func clean() async {
        guard !cleaning else { return }
        var items: [Item] = []
        var commands: [[String]] = []
        for row in rows where row.selected && blocker(row) == nil {
            if let c = row.target.command { commands.append(c) } else { items += eligible(row) }
        }
        items += eligibleArtifacts.map {
            Item(url: $0.url, size: $0.size, lastActivity: $0.projectActivity)
        }
        cleaning = true
        message = nil
        let toRemove = items
        let toRun = commands
        let allowed = [FileManager.default.homeDirectoryForCurrentUser.path]
            + projectRoots.map { $0.path }
        let wtToRemove: [WorktreeInfo] = worktreesSelected ? eligibleWorktrees : []
        let outcome = await Task.detached(priority: .userInitiated) { () -> (freed: Int64, failed: Int) in
            let files = DiskOps.remove(items: toRemove, commands: toRun, allowedPrefixes: allowed)
            let trees = WorktreeScanner.remove(wtToRemove, allowedPrefixes: allowed)
            return (files.freed + trees.freed, files.failed + trees.failed)
        }.value
        cleaning = false
        message = "Liberado \(Self.format(outcome.freed))"
            + (outcome.failed > 0 ? " · \(outcome.failed) item(ns) não puderam ser removidos" : "")
        await scan()
        if scannedOnce { await scanProjects() }
    }

    // MARK: - Crescimento e memória

    func refreshGrowth() async {
        let result = await Task.detached(priority: .utility) { () -> ([HistorySample], [Grower]) in
            let all = GrowthMonitor.samples(limit: 96)
            let cutoff = Date().addingTimeInterval(-24 * 3600)
            let recent = all.filter { $0.date >= cutoff }
            var found: [Grower] = []
            if let first = recent.first, let last = recent.last, first.url != last.url {
                found = GrowthMonitor.growers(from: first, to: last)
            }
            return (all, found)
        }.value
        growth = result.0
        growers = result.1
        watcherInstalled = GrowthMonitor.watcherInstalled
    }

    func enableWatcher() {
        Task {
            let error = await Task.detached(priority: .userInitiated) { () -> String? in
                GrowthMonitor.installWatcher()
            }.value
            message = error ?? "Monitoramento ativado: um registro por hora, só na tomada."
            await refreshGrowth()
        }
    }

    func refreshMemory() async {
        memory = await Task.detached(priority: .utility) { () -> MemorySnapshot in
            MemoryProbe.snapshot()
        }.value
    }

    func perform(_ action: MemoryAction) {
        pendingAction = nil
        Task {
            let ok = await Task.detached(priority: .userInitiated) { () -> Bool in
                MemoryProbe.run(action)
            }.value
            message = ok ? "\(action.title): concluído."
                         : "\(action.title): nada para parar ou o comando falhou."
            await refreshMemory()
        }
    }

    // MARK: - Projetos

    func addProjectRoot() {
        NSApp.activate(ignoringOtherApps: true)
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = true
        panel.prompt = "Usar esta pasta"
        panel.message = "Escolha a pasta onde ficam seus projetos"
        guard panel.runModal() == .OK else { return }
        for url in panel.urls where !projectRoots.contains(url) {
            projectRoots.append(url)
        }
        Task { await scanProjects() }
    }

    func removeProjectRoot(_ url: URL) {
        projectRoots.removeAll { $0 == url }
        artifacts.removeAll { $0.url.path.hasPrefix(url.path + "/") }
        worktrees.removeAll { $0.repo == url || $0.repo.path.hasPrefix(url.path + "/") }
        branchRepos.removeAll { $0.repo == url || $0.repo.path.hasPrefix(url.path + "/") }
    }

    // MARK: - Branches locais

    func branchCount(_ entry: RepoBranches) -> Int {
        entry.merged.count + (branchIncludeGone ? entry.gone.count : 0)
    }

    var branchRows: [RepoBranches] {
        branchRepos.filter { $0.merged.count + $0.gone.count > 0 }
    }

    var canCleanBranches: Bool {
        if selectedBranchRepos.isEmpty || cleaningBranches || cleaning { return false }
        return selectedBranchCount > 0 || branchRunGC
    }

    var selectedBranchRepos: [RepoBranches] {
        branchRepos.filter { branchSelected.contains($0.repo) }
    }

    var selectedBranchCount: Int {
        selectedBranchRepos.reduce(0) { $0 + branchCount($1) }
    }

    func toggleBranchRepo(_ entry: RepoBranches, on: Bool) {
        if on { branchSelected.insert(entry.repo) } else { branchSelected.remove(entry.repo) }
    }

    func copyRestoreCommands() {
        let text = removedBranches.map { $0.restoreCommand }.joined(separator: "\n")
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        message = "Comandos copiados. Cole no Terminal para recuperar."
    }

    func cleanBranches() async {
        guard !cleaningBranches, !cleaning else { return }
        let chosen = selectedBranchRepos
        guard !chosen.isEmpty else { return }
        cleaningBranches = true
        message = nil
        removedBranches = []
        let includeGone = branchIncludeGone
        let runGC = branchRunGC
        let allowed = [FileManager.default.homeDirectoryForCurrentUser.path]
            + projectRoots.map { $0.path }
        let outcome = await Task.detached(priority: .userInitiated) {
            BranchScanner.remove(chosen, includeGone: includeGone, runGC: runGC, allowedPrefixes: allowed)
        }.value
        cleaningBranches = false
        removedBranches = outcome.removed
        var text = "\(outcome.removed.count) branch(es) locais removidas"
        if outcome.freed > 0 { text += " · liberado \(Self.format(outcome.freed)) no .git" }
        if outcome.failed > 0 { text += " · \(outcome.failed) mantida(s) por segurança" }
        message = text
        branchSelected = []
        branchRepos = await BranchScanner.scan(roots: projectRoots)
        await scan()
    }

    func scanProjects() async {
        guard !projectRoots.isEmpty, !scanningProjects else { return }
        scanningProjects = true
        artifacts = await ProjectScanner.scan(roots: projectRoots)
        worktrees = await WorktreeScanner.scan(roots: projectRoots)
        branchRepos = await BranchScanner.scan(roots: projectRoots)
        let known = Set(branchRepos.map { $0.repo })
        branchSelected = branchSelected.intersection(known)
        scannedOnce = true
        scanningProjects = false
    }

    func reveal(_ url: URL) {
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    // MARK: - Abrir no login

    var launchAtLogin: Bool {
        get { SMAppService.mainApp.status == .enabled }
        set {
            do {
                if newValue { try SMAppService.mainApp.register() }
                else { try SMAppService.mainApp.unregister() }
            } catch {
                message = "Não foi possível alterar 'abrir no login' (rode o app a partir de /Applications)."
            }
            objectWillChange.send()
        }
    }
}
