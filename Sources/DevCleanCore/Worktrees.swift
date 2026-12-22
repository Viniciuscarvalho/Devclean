import Foundation

/// Uma worktree git vinculada (não a principal) de algum repositório.
public struct WorktreeInfo: Identifiable, Hashable, Sendable {
    public let path: String
    public let repo: String
    public let branch: String
    public let size: Int64
    public let lastActivity: Date
    /// nil = passou nas checagens de segurança. A idade é aplicada à parte,
    /// para o filtro da interface funcionar sem varrer de novo.
    public let keepReason: String?
    public var id: String { path }

    public func isRemovable(days: Int) -> Bool {
        keepReason == nil && (days == 0 || lastActivity < Date().addingTimeInterval(-Double(days) * 86_400))
    }
}

/// Uma worktree só sai se estiver desbloqueada, sem alterações nem arquivos novos, sem commits
/// só locais, sem arquivo ignorado que só exista nela (.env, chaves) e parada. As branches ficam.
public enum WorktreeScanner {
    /// Conteúdo ignorado pelo git que se recria sozinho.
    private static let regenerableNames: Set<String> = [
        "node_modules", "Pods", ".build", "build", "dist", "out", "target", "DerivedData",
        ".gradle", ".kotlin", ".next", ".nuxt", ".svelte-kit", ".turbo", ".vite", ".parcel-cache",
        ".expo", ".dart_tool", ".swiftpm", "xcuserdata", ".venv", "venv", "__pycache__",
        ".pytest_cache", ".mypy_cache", ".ruff_cache", ".cache", "coverage",
        ".DS_Store", ".eslintcache", "next-env.d.ts",
    ]
    private static let regenerableSuffixes = [".tsbuildinfo", ".pyc", ".log"]

    private static func isRegenerable(_ name: String) -> Bool {
        regenerableNames.contains(name) || regenerableSuffixes.contains { name.hasSuffix($0) }
    }

    /// Motivo para manter a worktree, ou nil se nada se perde ao removê-la.
    static func unsafeReason(_ path: String, repo: String) -> String? {
        let status = Git.run(["status", "--porcelain", "--untracked-files=normal"], in: path)
        if !status.ok { return "o git não conseguiu ler o estado" }
        if !status.out.isEmpty { return "alterações não commitadas" }
        let ahead = Git.run(["log", "--oneline", "-n", "1", "HEAD", "--not", "--remotes"], in: path)
        if !ahead.ok { return "o git não conseguiu ler os commits" }
        if !ahead.out.isEmpty { return "commits que não estão em nenhum remoto" }

        // Arquivos ignorados não aparecem no `git status`, mas somem junto com a worktree.
        let ignored = Git.run(["status", "--porcelain", "-z", "--ignored", "--untracked-files=normal"], in: path)
        if !ignored.ok { return "o git não conseguiu ler os arquivos ignorados" }
        for entry in ignored.out.split(separator: "\0") where entry.hasPrefix("!! ") {
            var relative = String(entry.dropFirst(3))
            if relative.hasSuffix("/") { relative.removeLast() }
            let name = relative.split(separator: "/").last.map(String.init) ?? relative
            if isRegenerable(name) { continue }
            // Cópia idêntica à do projeto principal: nada se perde.
            let mine = path + "/" + relative
            if FileTools.info(mine)?.kind == .file,
               FileManager.default.contentsEqual(atPath: mine, andPath: repo + "/" + relative) { continue }
            return "arquivo ignorado pelo git que só existe aqui: \(relative)"
        }
        return nil
    }

    private static func probe(_ path: String) -> ActivityProbe {
        ActivityProbe(path: path, skipping: ProjectScanner.artifactNames)
    }

    public static func inspect(repo: String, area: SafeArea) -> [WorktreeInfo] {
        // A primeira é sempre a worktree principal: nunca se mexe nela.
        guard let list = Git.worktrees(of: repo)?.dropFirst() else { return [] }
        var out: [WorktreeInfo] = []
        for tree in list where area.contains(tree.path) && FileTools.isDirectory(tree.path) {
            let reason = tree.locked ? "bloqueada (git worktree lock)" : unsafeReason(tree.path, repo: repo)
            out.append(WorktreeInfo(
                path: tree.path,
                repo: repo,
                branch: tree.branch.isEmpty ? "(sem branch)" : tree.branch,
                size: reason == nil ? FileTools.size(tree.path) : 0,
                lastActivity: probe(tree.path).latest(),
                keepReason: reason))
        }
        return out
    }

    /// Conferência final, na hora de apagar.
    static func reasonToKeep(_ tree: WorktreeInfo, minDays: Int, area: SafeArea) -> String? {
        if let reason = tree.keepReason { return reason }
        guard area.contains(tree.path) else { return "fora da área permitida" }
        // Sem --force o git também recusa uma bloqueada; aqui só dá um motivo claro.
        if let reason = unsafeReason(tree.path, repo: tree.repo) { return reason }
        let cutoff = Date().addingTimeInterval(-Double(minDays) * 86_400)
        if minDays > 0 && probe(tree.path).latest() >= cutoff { return "voltou a ser usada" }
        return nil
    }
}
