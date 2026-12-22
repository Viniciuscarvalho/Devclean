import AppKit
import DevCleanCore
import Foundation
import ServiceManagement

@MainActor
final class CleanerModel: ObservableObject {
    struct Row: Identifiable {
        let target: Target
        var scan = TargetScan()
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

    private static let home = FileManager.default.homeDirectoryForCurrentUser.path
    private static let catalog = Catalog(home: home)
    /// Reabrir o menu dentro deste prazo reaproveita a última medição.
    private static let scanLifetime: TimeInterval = 10 * 60

    @Published var rows: [Row] = catalog.targets.map { Row(target: $0) }
    @Published var infos: [Info] = catalog.infoFolders.map { Info(folder: $0) }
    @Published var infosExpanded = false {
        didSet { if infosExpanded { Task { await measureInfos() } } }
    }
    @Published var measuringInfos = false
    private var lastScan: Date?
    private var lastInfoScan: Date?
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
    @Published var branchSelected: Set<String> = []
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

    private var settings: CleanSettings {
        var out = CleanSettings()
        out.days = days
        return out
    }

    /// Categorias de ferramentas que existem neste Mac.
    var visibleRowIDs: Set<String> {
        // Antes da primeira medição ainda não dá para saber: mostra todas.
        if lastScan == nil { return Set(rows.map { $0.id }) }
        return Set(rows.filter { $0.scan.present }.map { $0.id })
    }

    func eligible(_ row: Row) -> [Item] {
        let minDays = row.target.policy.minDays(settings)
        return row.scan.items.filter { $0.isIdle(days: minDays) }
    }

    func bytes(_ row: Row) -> Int64 { eligible(row).reduce(0) { $0 + $1.size } }

    /// Nome do app que precisa ser fechado antes, se estiver rodando.
    func blocker(_ row: Row) -> String? {
        guard let app = row.target.blockedBy else { return nil }
        let running = !NSRunningApplication.runningApplications(withBundleIdentifier: app.bundleID).isEmpty
        return running ? app.name : nil
    }

    func artifacts(ofKind id: String) -> [ProjectArtifact] {
        artifacts.filter { $0.kind == id }
    }

    /// Quanto esse tipo liberaria agora, já com o filtro de idade aplicado.
    func bytes(ofKind id: String) -> Int64 {
        artifacts(ofKind: id).filter { $0.item.isIdle(days: days) }.reduce(0) { $0 + $1.item.size }
    }

    /// No mínimo 1 dia, mesmo com "Qualquer idade": uma execução pode estar em andamento.
    private var worktreeDays: Int { max(days, 1) }

    var eligibleWorktrees: [WorktreeInfo] { worktrees.filter { $0.isRemovable(days: worktreeDays) } }
    var keptWorktrees: Int { worktrees.count - eligibleWorktrees.count }
    var worktreeBytes: Int64 { eligibleWorktrees.reduce(0) { $0 + $1.size } }

    /// O que o botão Limpar faria agora. O total da tela e a limpeza saem deste mesmo plano.
    var plan: CleanPlan {
        var out = CleanPlan()
        for row in rows where row.selected && row.scan.present && blocker(row) == nil {
            if let command = row.target.command {
                out.add(command: command)
            } else {
                out.add(row.scan.items, minDays: row.target.policy.minDays(settings))
            }
        }
        let chosen = artifacts.filter { kindSelected[$0.kind] == true }
        out.add(chosen.map { $0.item }, minDays: days)
        if worktreesSelected { out.add(worktrees: worktrees, minDays: worktreeDays) }
        return out
    }

    private var area: SafeArea { SafeArea([Self.home] + projectRoots.map { $0.path }) }

    // MARK: - Ações

    /// Ao abrir o menu: só mede de novo se a última medição já envelheceu.
    func scanIfNeeded() async {
        refreshDisk()
        if let last = lastScan, Date().timeIntervalSince(last) < Self.scanLifetime { return }
        await scan()
    }

    func scan() async {
        guard !scanning, !cleaning else { return }
        scanning = true
        let result = await Scanner.scan(Self.catalog)
        for i in rows.indices { rows[i].scan = result[rows[i].id] ?? TargetScan() }
        lastScan = Date()
        lastInfoScan = nil
        refreshDisk()
        scanning = false
        if infosExpanded { await measureInfos() }
    }

    /// As pastas só informativas são as maiores do disco; só são medidas com a seção aberta.
    private func measureInfos() async {
        guard !measuringInfos else { return }
        if let last = lastInfoScan, Date().timeIntervalSince(last) < Self.scanLifetime { return }
        measuringInfos = true
        let sizes = await Scanner.measure(Self.catalog.infoFolders)
        for i in infos.indices { infos[i].size = sizes[infos[i].id] ?? 0 }
        lastInfoScan = Date()
        measuringInfos = false
    }

    func clean() async {
        guard !cleaning, !cleaningBranches else { return }
        cleaning = true
        message = nil
        let todo = plan
        let allowed = area
        let home = Self.home
        let outcome = await Task.detached(priority: .userInitiated) { () -> CleanResult in
            Cleaner.run(todo, area: allowed, home: home)
        }.value
        cleaning = false
        message = Self.summary(outcome)
        await scan()
        if scannedOnce { await scanProjects() }
    }

    private static func summary(_ result: CleanResult) -> String {
        var text = "Removido \(format(result.removedBytes)) · o disco ganhou \(format(result.gainedBytes))"
        if result.removedBytes > 100_000_000 && result.gainedBytes < result.removedBytes / 2 {
            text += " (o resto pode ser arquivo compartilhado ou snapshot do Time Machine)"
        }
        if result.skippedActive > 0 { text += " · \(result.skippedActive) mantido(s): voltaram a ser usados" }
        if result.failed > 0 { text += " · \(result.failed) não puderam ser removidos" }
        return text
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
        let prefix = url.path + "/"
        artifacts.removeAll { $0.item.path.hasPrefix(prefix) }
        worktrees.removeAll { $0.repo == url.path || $0.repo.hasPrefix(prefix) }
        branchRepos.removeAll { $0.repo == url.path || $0.repo.hasPrefix(prefix) }
    }

    // MARK: - Branches locais

    func branchCount(_ entry: RepoBranches) -> Int {
        entry.candidates(includeGone: branchIncludeGone).count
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
        let allowed = area
        let outcomes = await Task.detached(priority: .userInitiated) { () -> [BranchOutcome] in
            chosen.map { BranchScanner.remove($0, includeGone: includeGone, runGC: runGC, area: allowed) }
        }.value
        cleaningBranches = false
        removedBranches = outcomes.flatMap { $0.removed }
        let kept = outcomes.reduce(0) { $0 + $1.kept.count }
        var freed: Int64 = 0
        for (entry, outcome) in zip(chosen, outcomes) {
            if let after = outcome.gitSizeAfter { freed += max(0, entry.gitSize - after) }
        }
        var text = "\(removedBranches.count) branch(es) locais removidas"
        if freed > 0 { text += " · .git \(Self.format(freed)) menor" }
        if kept > 0 { text += " · \(kept) mantida(s) por segurança" }
        message = text
        branchSelected = []
        await scanProjects()
    }

    func scanProjects() async {
        guard !projectRoots.isEmpty, !scanningProjects else { return }
        scanningProjects = true
        let report = await ProjectScanner.scan(roots: projectRoots.map { $0.path }, area: area)
        artifacts = report.artifacts
        worktrees = report.worktrees
        branchRepos = report.branches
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
