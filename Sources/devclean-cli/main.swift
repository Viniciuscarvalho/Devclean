import DevCleanCore
import Foundation

setvbuf(stdout, nil, _IOLBF, 0)   // no log do launchd, cada linha sai na hora

func warn(_ text: String) { FileHandle.standardError.write(Data((text + "\n").utf8)) }
func section(_ title: String) { print("\n== \(title) ==") }
func human(_ bytes: Int64) -> String {
    let kb = Double(bytes) / 1024
    if kb >= 1_048_576 { return String(format: "%.1f GB", kb / 1_048_576) }
    if kb >= 1024 { return String(format: "%.0f MB", kb / 1024) }
    return String(format: "%.0f KB", kb)
}

struct Runner {
    let options: Options
    let home: String
    let area: SafeArea
    var total: Int64 = 0

    private var freeGB: Int { Int(FileTools.freeBytes(at: home) / 1_073_741_824) }

    mutating func run() async -> Int32 {
        if options.ifLow > 0 && freeGB >= options.ifLow {
            print("Espaço livre: \(freeGB) GB (limite \(options.ifLow) GB). Nada a fazer.")
            return 0
        }
        let stamp = DateFormatter()
        stamp.locale = Locale(identifier: "en_US_POSIX")
        stamp.dateFormat = "yyyy-MM-dd HH:mm:ss"
        print("devclean — \(stamp.string(from: Date())) — modo: \(options.apply ? "APPLY" : "DRY-RUN") — livre: \(freeGB) GB")

        let before = FileTools.freeBytes(at: home)
        var code: Int32 = 0
        if options.repos.isEmpty {
            await cleanCatalog()
            let repos = options.worktrees || options.branches ? findRepos() : []
            if options.worktrees { cleanWorktrees(repos) }
            if options.branches { cleanBranches(repos) }
            if options.docker { cleanDocker() }
            await reportOnly()
        } else {
            // --repo: só as branches dos projetos pedidos. Nenhuma outra limpeza roda.
            code = cleanNamedRepos()
        }

        section("Resumo")
        if options.apply {
            let gained = Cleaner.gain(since: before, expecting: total, home: home)
            print("  Removido: ~\(human(total)) — o disco ganhou \(human(gained)) — livre agora: \(freeGB) GB")
            if total > 100_000_000 && gained < total / 2 {
                print("  A diferença costuma ser arquivo compartilhado (clones, hard links), snapshot do")
                print("  Time Machine ou outro programa gravando ao mesmo tempo.")
            }
        } else {
            print("  Seria liberado: ~\(human(total)) — rode com --apply para executar.")
        }
        return code
    }

    // MARK: - Caches

    private mutating func cleanCatalog() async {
        var settings = CleanSettings()
        settings.days = options.days
        settings.gradleDays = options.gradleDays
        settings.simulatorDays = options.simulatorDays
        let catalog = Catalog(home: home, keepVersions: options.keepVersions)
        let scans = await Scanner.scan(catalog)

        for target in catalog.targets {
            var wanted = target.defaultSelected
            if target.id == "gradle-modules" { wanted = options.gradleDeps }
            if target.id == "sim-idle" { wanted = options.simulatorDays > 0 }
            guard wanted, let scan = scans[target.id], scan.present else { continue }

            let minDays = target.policy.minDays(settings)
            section(target.title + (minDays > 0 ? " (sem uso há \(minDays) dias)" : ""))
            if let app = target.blockedBy, !options.force, AppRef.isRunning(app) {
                print("  \(app.name) está aberto, pulando (use --force para ignorar).")
                continue
            }
            var plan = CleanPlan()
            if let command = target.command { plan.add(command: command) } else { plan.add(scan.items, minDays: minDays) }
            execute(plan)
        }
    }

    private mutating func execute(_ plan: CleanPlan) {
        if plan.isEmpty { print("  nada para limpar"); return }
        guard options.apply else {
            for entry in plan.effectiveEntries { print("  removeria \(human(entry.item.size))  \(entry.item.path)") }
            for tree in plan.worktrees { print("  removeria \(human(tree.size))  \(tree.path)  [\(tree.branch)]") }
            for command in plan.commands { print("  rodaria: \(command.joined(separator: " "))") }
            total += plan.estimatedBytes
            return
        }
        let result = Cleaner.run(plan, area: area, home: home, measureGain: false) { event in
            switch event {
            case .removed(let path, let size): print("  removido  \(human(size))  \(path)")
            case .skipped(let path, let reason): print("  mantido   \(path) — \(reason)")
            case .failed(let path): print("  falhou    \(path)")
            }
        }
        total += result.removedBytes
    }

    // MARK: - Git

    private func findRepos() -> [String] {
        let roots = options.roots.isEmpty ? [home + "/Developer"] : options.roots
        let repos = ProjectScanner.repos(in: roots).filter { area.contains($0) }
        if repos.isEmpty { print("\n  nenhum repositório encontrado em: \(roots.joined(separator: " ")) (use --root PASTA)") }
        return repos
    }

    private mutating func cleanWorktrees(_ repos: [String]) {
        if repos.isEmpty { return }
        section("Git worktrees (paradas há \(options.worktreeDays) dias, limpas e sem commits fora do remoto)")
        var plan = CleanPlan()
        for repo in repos {
            let trees = WorktreeScanner.inspect(repo: repo, area: area)
            for tree in trees where !tree.isRemovable(days: options.worktreeDays) {
                print("  mantida   \(tree.path)  [\(tree.branch)] — \(tree.keepReason ?? "atividade nos últimos \(options.worktreeDays) dias")")
            }
            plan.add(worktrees: trees, minDays: options.worktreeDays)
        }
        execute(plan)
        print("  Os branches continuam no repositório; só a cópia de trabalho é removida.")
    }

    private func branchHeader() {
        section("Branches locais (mescladas, paradas há \(options.branchDays)+ dias; o remoto nunca é tocado)")
    }

    private mutating func cleanNamedRepos() -> Int32 {
        branchHeader()
        var code: Int32 = 0
        for name in options.repos {
            guard let path = FileTools.realPath(name), FileTools.isDirectory(path + "/.git") else {
                warn("  \(name) — não é a pasta principal de um repositório git")
                code = 1
                continue
            }
            guard area.contains(path) else {
                warn("  \(path) — fora do HOME, recusado")
                code = 1
                continue
            }
            cleanBranches(of: path)
        }
        branchFooter()
        return code
    }

    private mutating func cleanBranches(_ repos: [String]) {
        if repos.isEmpty { return }
        branchHeader()
        for repo in repos { cleanBranches(of: repo) }
        branchFooter()
    }

    private func branchFooter() {
        print("  Branches só locais e não mescladas nunca são tocadas.")
        if options.branchGone {
            print("  Dica: rode 'git fetch --prune' no projeto antes, para o git saber quais remotos foram apagados.")
        }
    }

    private mutating func cleanBranches(of repo: String) {
        print("  \(repo)")
        guard let entry = BranchScanner.inspect(repo: repo, minDays: options.branchDays) else {
            print("    sem main/master para comparar, pulando")
            return
        }
        func why(_ kind: BranchCandidate.Kind) -> String {
            kind == .merged ? "mesclada em \(entry.base)" : "remoto apagado"
        }
        for branch in entry.recent where branch.kind == .merged || options.branchGone {
            print("    mantida   \(branch.name) — atualizada há menos de \(options.branchDays) dias")
        }
        let wanted = entry.candidates(includeGone: options.branchGone)
        if wanted.isEmpty { print("    nada para limpar") }
        guard options.apply else {
            for branch in wanted { print("    removeria \(branch.name) (\(why(branch.kind))) [\(branch.sha)]") }
            if options.gc { print("    rodaria git gc (.git hoje: \(human(entry.gitSize)))") }
            return
        }
        let outcome = BranchScanner.remove(entry, includeGone: options.branchGone, runGC: options.gc, area: area)
        for branch in outcome.removed {
            print("    removida  \(branch.name) (\(why(branch.kind))) — recuperar: git branch \(branch.name) \(branch.sha)")
        }
        for kept in outcome.kept { print("    mantida   \(kept.name) — \(kept.reason)") }
        if let after = outcome.gitSizeAfter {
            print("    git gc: \(human(entry.gitSize)) → \(human(after))")
            total += max(0, entry.gitSize - after)
        }
    }

    // MARK: - Docker e relatório

    private func cleanDocker() {
        section("Docker (imagens e cache de build antigos; volumes são preservados)")
        let path = ["PATH": ProcessRunner.toolPath + ":" + (ProcessInfo.processInfo.environment["PATH"] ?? "")]
        func docker(_ args: [String]) -> String? {
            ProcessRunner.text(["/usr/bin/env", "docker"] + args, environment: path)
        }
        guard docker(["info"]) != nil else {
            print("  daemon do Docker não está rodando (rode 'colima start' antes), pulando.")
            return
        }
        print(docker(["system", "df"]) ?? "")
        guard options.apply else {
            print("  rodaria: docker builder prune (7 dias) e docker image prune (30 dias)")
            return
        }
        print(docker(["builder", "prune", "-af", "--filter", "until=168h"]) ?? "  builder prune falhou")
        print(docker(["image", "prune", "-af", "--filter", "until=720h"]) ?? "  image prune falhou")
        _ = ProcessRunner.status(["/usr/bin/env", "colima", "ssh", "--", "sudo", "fstrim", "-a"], environment: path)
    }

    private func reportOnly() async {
        if options.apply { return }   // medir estas pastas é caro e não muda a limpeza
        section("Só relatório — decida manualmente")
        let folders = Catalog(home: home).infoFolders
        let sizes = await Scanner.measure(folders)
        for folder in folders {
            guard let size = sizes[folder.id], size > 0 else { continue }
            print("  \(human(size))  \(folder.title)" + (folder.note.map { " — \($0)" } ?? ""))
        }
    }
}

// MARK: - Entrada

let options: Options
do {
    options = try Options(Array(CommandLine.arguments.dropFirst()))
} catch let error as UsageError {
    warn(error.message + "\nUse --help para ver as opções.")
    exit(2)
}
if options.mode == .help { print(Options.help); exit(0) }

// $HOME, e não o cadastro do usuário: é o que permite testar numa HOME falsa.
let environmentHome = ProcessInfo.processInfo.environment["HOME"] ?? ""
guard environmentHome.hasPrefix("/"), let home = FileTools.realPath(environmentHome), home != "/" else {
    warn("HOME inválido.")
    exit(1)
}
switch options.mode {
case .installAgent:
    let executable = Bundle.main.executablePath ?? CommandLine.arguments[0]
    exit(Agent(home: home).install(executable: executable, ifLow: options.agentIfLow))
case .uninstallAgent:
    exit(Agent(home: home).uninstall())
default:
    var runner = Runner(options: options, home: home, area: SafeArea([home]))
    exit(await runner.run())
}
