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
        let text = String(data: data, encoding: .utf8) ?? ""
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

            var reason: String? = nil
            if block.locked {
                reason = "bloqueada"
            } else {
                let status = git(["status", "--porcelain"], in: wt)
                if !status.ok {
                    reason = "não deu para ler o estado"
                } else if !status.out.isEmpty {
                    reason = "alterações não commitadas"
                } else {
                    let ahead = git(["log", "--oneline", "-n", "1", "HEAD", "--not", "--remotes"], in: wt)
                    if !ahead.ok || !ahead.out.isEmpty { reason = "commits fora do remoto" }
                }
            }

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
