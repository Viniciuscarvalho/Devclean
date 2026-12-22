import Foundation

/// Uma worktree git vinculada (não a principal) de algum repositório.
struct WorktreeInfo: Identifiable, Hashable, Sendable {
    let path: URL
    let repo: URL
    let branch: String
    let size: Int64
    /// Última modificação (até 2 níveis, sem entrar em node_modules e similares).
    let lastActivity: Date
    /// nil = passou nas checagens de segurança. A idade é aplicada à parte,
    /// pelo filtro da interface, para o seletor funcionar sem varrer de novo.
    let keepReason: String?
    var id: URL { path }
}

/// Mesmas regras do devclean.sh: uma worktree só é removida se estiver desbloqueada,
/// sem alterações nem arquivos novos, sem commits que existam só nela e parada.
/// A remoção usa `git worktree remove` SEM --force: o git recusa sozinho se achar algo
/// que valha guardar. Os branches continuam no repositório.
enum WorktreeScanner {
    private static let skipDescent: Set<String> = [
        "node_modules", "Pods", ".build", "DerivedData", "Library", ".Trash",
    ]
    private static let artifactNames: Set<String> = [
        "node_modules", "Pods", ".build", "DerivedData", "build", ".gradle", ".next", "target", ".venv",
    ]

    /// Conteúdo ignorado pelo git que se recria sozinho. Mesma lista do devclean.sh (regenerable).
    private static let regenerableNames: Set<String> = [
        "node_modules", "Pods", ".build", "build", "dist", "out", "target", "DerivedData",
        ".gradle", ".kotlin", ".next", ".nuxt", ".svelte-kit", ".turbo", ".vite", ".parcel-cache",
        ".expo", ".dart_tool", ".swiftpm", "xcuserdata", ".venv", "venv", "__pycache__",
        ".pytest_cache", ".mypy_cache", ".ruff_cache", ".cache", "coverage",
        ".DS_Store", ".eslintcache", "next-env.d.ts",
    ]
    private static let regenerableSuffixes = [".tsbuildinfo", ".pyc", ".log"]

    private struct Block {
        var path = ""
        var branch = ""
        var locked = false
    }

    // MARK: - git

    @discardableResult
    static func git(_ args: [String], in dir: URL) -> (ok: Bool, out: String) {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/git")
        p.arguments = ["-C", dir.path] + args
        var env = ProcessInfo.processInfo.environment
        env["GIT_OPTIONAL_LOCKS"] = "0"   // status não pode tomar o lock do índice de um agente em execução
        p.environment = env
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = FileHandle.nullDevice
        do { try p.run() } catch { return (false, "") }
        // Lê tudo antes de esperar: evita travar se a saída encher o buffer do pipe.
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        // Nunca devolve "" por causa de um nome fora do UTF-8: vazio significaria "limpa".
        let text = String(decoding: data, as: UTF8.self)
        return (p.terminationStatus == 0, text.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    private static func parse(_ text: String) -> [Block] {
        var blocks: [Block] = []
        var current: Block? = nil
        for line in text.split(separator: "\n", omittingEmptySubsequences: false) {
            if line.hasPrefix("worktree ") {
                if let c = current { blocks.append(c) }
                current = Block(path: String(line.dropFirst("worktree ".count)))
            } else if line.hasPrefix("branch ") {
                current?.branch = String(line.dropFirst("branch refs/heads/".count))
            } else if line == "detached" {
                current?.branch = "(detached)"
            } else if line.hasPrefix("locked") {
                current?.locked = true
            }
        }
        if let c = current { blocks.append(c) }
        return blocks
    }

    // MARK: - descoberta

    /// Repositórios principais: pastas que têm um DIRETÓRIO .git
    /// (worktrees vinculadas têm um arquivo .git e não entram aqui).
    static func repos(in roots: [URL], maxDepth: Int = 5) -> [URL] {
        let fm = FileManager.default
        var found: [URL] = []
        var queue: [(URL, Int)] = roots.map { ($0, 0) }
        var visited = Set<String>()

        while let (dir, depth) = queue.popLast() {
            guard visited.insert(dir.standardizedFileURL.path).inserted else { continue }

            var isDir: ObjCBool = false
            let dotGit = dir.appendingPathComponent(".git").path
            if fm.fileExists(atPath: dotGit, isDirectory: &isDir), isDir.boolValue {
                found.append(dir)
                continue   // não desce em repositórios
            }
            guard depth < maxDepth,
                  let entries = try? fm.contentsOfDirectory(
                    at: dir,
                    includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey],
                    options: []) else { continue }
            for entry in entries {
                if skipDescent.contains(entry.lastPathComponent) { continue }
                let v = try? entry.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
                if v?.isDirectory == true, v?.isSymbolicLink != true {
                    queue.append((entry, depth + 1))
                }
            }
        }
        return found
    }

    static func scan(roots: [URL]) async -> [WorktreeInfo] {
        let repoList = repos(in: roots)
        return await withTaskGroup(of: [WorktreeInfo].self) { group in
            for repo in repoList {
                group.addTask { WorktreeScanner.inspect(repo: repo) }
            }
            var all: [WorktreeInfo] = []
            for await list in group { all += list }
            return all.sorted { $0.size > $1.size }
        }
    }

    /// Motivo para manter a worktree, ou nil se nada se perde ao removê-la.
    private static func unsafeReason(_ wt: URL, repo: URL) -> String? {
        let status = git(["status", "--porcelain", "--untracked-files=normal"], in: wt)
        if !status.ok { return "não deu para ler o estado" }
        if !status.out.isEmpty { return "alterações não commitadas" }
        let ahead = git(["log", "--oneline", "-n", "1", "HEAD", "--not", "--remotes"], in: wt)
        if !ahead.ok || !ahead.out.isEmpty { return "commits fora do remoto" }
        return preciousIgnored(wt, repo: repo)
    }

    /// Arquivos ignorados (.env, chaves, notas) não aparecem no `git status`, mas somem junto com
    /// a worktree. Uma cópia idêntica à do projeto principal não conta: nada se perde.
    private static func preciousIgnored(_ wt: URL, repo: URL) -> String? {
        let listing = git(["status", "--porcelain", "-z", "--ignored", "--untracked-files=normal"], in: wt)
        if !listing.ok { return "não deu para ler os arquivos ignorados" }
        let fm = FileManager.default
        for entry in listing.out.split(separator: "\0") where entry.hasPrefix("!! ") {
            let relative = String(entry.dropFirst(3))
            let name = (relative as NSString).lastPathComponent
            if regenerableNames.contains(name) { continue }
            if regenerableSuffixes.contains(where: { name.hasSuffix($0) }) { continue }
            let mine = wt.appendingPathComponent(relative).path
            let main = repo.appendingPathComponent(relative).path
            let type = (try? fm.attributesOfItem(atPath: mine))?[.type] as? FileAttributeType
            if type == .typeRegular && fm.contentsEqual(atPath: mine, andPath: main) { continue }
            return "\(relative) só existe nela"
        }
        return nil
    }

    private static func inspect(repo: URL) -> [WorktreeInfo] {
        let listing = git(["worktree", "list", "--porcelain"], in: repo)
        guard listing.ok else { return [] }
        let home = FileManager.default.homeDirectoryForCurrentUser.path + "/"
        var out: [WorktreeInfo] = []

        // O primeiro bloco é sempre a worktree principal: nunca se mexe nela.
        for block in parse(listing.out).dropFirst() {
            let wt = URL(fileURLWithPath: block.path, isDirectory: true)
            guard wt.path.hasPrefix(home),
                  FileManager.default.fileExists(atPath: wt.path) else { continue }

            let reason: String? = block.locked ? "bloqueada" : unsafeReason(wt, repo: repo)

            let activity = DiskOps.lastActivity(wt, skippingChildren: artifactNames)
            let size: Int64 = reason == nil ? DiskOps.directorySize(wt) : 0
            out.append(WorktreeInfo(
                path: wt,
                repo: repo,
                branch: block.branch.isEmpty ? "(sem branch)" : block.branch,
                size: size,
                lastActivity: activity,
                keepReason: reason))
        }
        return out
    }

    // MARK: - remoção

    static func remove(_ list: [WorktreeInfo], allowedPrefixes: [String]) -> (freed: Int64, failed: Int) {
        let prefixes = allowedPrefixes.map { $0.hasSuffix("/") ? $0 : $0 + "/" }
        var freed: Int64 = 0
        var failed = 0
        var touchedRepos = Set<URL>()

        for wt in list {
            let allowed = prefixes.contains(where: { wt.path.path.hasPrefix($0) })
            guard allowed, wt.keepReason == nil else { failed += 1; continue }
            // Confere de novo: algo pode ter mudado desde a varredura.
            guard unsafeReason(wt.path, repo: wt.repo) == nil else { failed += 1; continue }
            // Sem --force: o git recusa se achar alterações ou arquivos novos.
            let result = git(["worktree", "remove", wt.path.path], in: wt.repo)
            if result.ok {
                freed += wt.size
                touchedRepos.insert(wt.repo)
            } else {
                failed += 1
            }
        }
        for repo in touchedRepos { git(["worktree", "prune"], in: repo) }
        return (freed, failed)
    }
}
