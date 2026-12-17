import Foundation

/// Uma branch local que pode sair sem perder trabalho.
struct BranchCandidate: Identifiable, Hashable, Sendable {
    enum Kind: String, Sendable {
        case merged   // o commit já está na branch base
        case gone     // o remoto foi apagado (típico de PR com squash)
    }
    let name: String
    let sha: String
    let kind: Kind
    var id: String { name }
}

/// Branches locais removíveis de um projeto.
struct RepoBranches: Identifiable, Hashable, Sendable {
    let repo: URL
    /// Ref usada na comparação: origin/main, origin/master ou main local.
    let base: String
    let merged: [BranchCandidate]
    let gone: [BranchCandidate]
    /// Tamanho da pasta .git, para o usuário ver o que o `git gc` pode ajudar.
    let gitSize: Int64
    /// Branches que ficam porque foram atualizadas há pouco tempo.
    let recent: Int
    var id: URL { repo }
    var name: String { repo.lastPathComponent }
}

/// Mesmas regras do devclean.sh (--branches): só branches LOCAIS, nunca o remoto.
/// Uma branch só sai se não for a atual, não estiver em nenhuma worktree, não for protegida,
/// já estiver dentro da branch base (ou, opt-in, tiver o remoto apagado) e estiver parada há dias.
enum BranchScanner {
    /// Idade mínima da última atualização da branch.
    static let minAgeDays = 14

    private static let protectedNames: Set<String> = [
        "main", "master", "develop", "development", "dev", "trunk", "staging", "production",
    ]
    private static let protectedPrefixes = ["release/", "hotfix/"]

    static func isProtected(_ name: String) -> Bool {
        if protectedNames.contains(name) { return true }
        for prefix in protectedPrefixes where name.hasPrefix(prefix) { return true }
        return false
    }

    // MARK: - descoberta

    static func scan(roots: [URL]) async -> [RepoBranches] {
        let repoList = WorktreeScanner.repos(in: roots)
        return await withTaskGroup(of: RepoBranches?.self) { group in
            for repo in repoList {
                group.addTask { BranchScanner.inspect(repo: repo) }
            }
            var all: [RepoBranches] = []
            for await found in group {
                if let found = found { all.append(found) }
            }
            return all.sorted { lhs, rhs in
                (lhs.merged.count + lhs.gone.count) > (rhs.merged.count + rhs.gone.count)
            }
        }
    }

    /// Base da comparação: origin/HEAD, depois origin/main|master, depois main|master locais.
    static func baseRef(of repo: URL) -> String? {
        let head = WorktreeScanner.git(["symbolic-ref", "--short", "-q", "refs/remotes/origin/HEAD"], in: repo)
        if head.ok, !head.out.isEmpty, refExists("refs/remotes/\(head.out)", in: repo) {
            return head.out
        }
        for name in ["main", "master"] {
            if refExists("refs/remotes/origin/\(name)", in: repo) { return "origin/\(name)" }
            if refExists("refs/heads/\(name)", in: repo) { return name }
        }
        return nil
    }

    private static func refExists(_ ref: String, in repo: URL) -> Bool {
        WorktreeScanner.git(["rev-parse", "-q", "--verify", ref], in: repo).ok
    }

    /// Nomes de branches em uso: a atual e as de qualquer worktree.
    private static func checkedOut(in repo: URL) -> Set<String> {
        let listing = WorktreeScanner.git(["worktree", "list", "--porcelain"], in: repo)
        var names = Set<String>()
        for line in listing.out.split(separator: "\n") where line.hasPrefix("branch refs/heads/") {
            names.insert(String(line.dropFirst("branch refs/heads/".count)))
        }
        return names
    }

    /// Há quantos dias a ref da branch mudou pela última vez (reflog; senão, o commit).
    private static func idleDays(_ name: String, in repo: URL) -> Int? {
        let reflog = WorktreeScanner.git(
            ["reflog", "show", "--date=unix", "--format=%gd", "refs/heads/\(name)"], in: repo)
        var stamp: TimeInterval?
        if let first = reflog.out.split(separator: "\n").first,
           let open = first.firstIndex(of: "{"), let close = first.firstIndex(of: "}"), open < close {
            stamp = TimeInterval(first[first.index(after: open)..<close])
        }
        if stamp == nil {
            let commit = WorktreeScanner.git(["log", "-1", "--format=%ct", "refs/heads/\(name)"], in: repo)
            stamp = TimeInterval(commit.out)
        }
        guard let seconds = stamp else { return nil }
        return Int(Date().timeIntervalSince1970 - seconds) / 86_400
    }

    private static func inspect(repo: URL) -> RepoBranches? {
        guard let base = baseRef(of: repo) else { return nil }
        let baseName = base.hasPrefix("origin/") ? String(base.dropFirst("origin/".count)) : base

        let mergedOut = WorktreeScanner.git(["branch", "--merged", base, "--format=%(refname:short)"], in: repo)
        let mergedSet = Set(mergedOut.out.split(separator: "\n").map(String.init))
        let inUse = checkedOut(in: repo)

        let refs = WorktreeScanner.git(
            ["for-each-ref", "--format=%(refname:short)|%(upstream:track)|%(objectname:short)", "refs/heads"],
            in: repo)

        var merged: [BranchCandidate] = []
        var gone: [BranchCandidate] = []
        var recent = 0

        for line in refs.out.split(separator: "\n") {
            let parts = line.split(separator: "|", omittingEmptySubsequences: false)
            guard parts.count == 3 else { continue }
            let name = String(parts[0])
            let track = String(parts[1])
            let sha = String(parts[2])
            if name == baseName || isProtected(name) || inUse.contains(name) { continue }

            let kind: BranchCandidate.Kind
            if mergedSet.contains(name) {
                kind = .merged
            } else if track == "[gone]" {
                kind = .gone
            } else {
                continue
            }
            guard let idle = idleDays(name, in: repo), idle >= minAgeDays else {
                recent += 1
                continue
            }
            let candidate = BranchCandidate(name: name, sha: sha, kind: kind)
            if kind == .merged { merged.append(candidate) } else { gone.append(candidate) }
        }

        merged.sort { $0.name < $1.name }
        gone.sort { $0.name < $1.name }
        let gitSize = DiskOps.directorySize(repo.appendingPathComponent(".git"))
        return RepoBranches(repo: repo, base: base, merged: merged, gone: gone, gitSize: gitSize, recent: recent)
    }

    // MARK: - remoção

    /// Remove as branches dos projetos escolhidos. Cada branch é reverificada na hora de apagar,
    /// porque o estado pode ter mudado desde a varredura. `git gc` é opcional e sem --prune=now,
    /// para manter o reflog e a chance de recuperar uma branch.
    static func remove(_ repos: [RepoBranches], includeGone: Bool, runGC: Bool,
                       allowedPrefixes: [String]) -> (removed: Int, failed: Int, freed: Int64) {
        let prefixes = allowedPrefixes.map { $0.hasSuffix("/") ? $0 : $0 + "/" }
        var removed = 0
        var failed = 0
        var freed: Int64 = 0

        for entry in repos {
            guard prefixes.contains(where: { entry.repo.path.hasPrefix($0) }) else {
                failed += 1
                continue
            }
            guard let base = baseRef(of: entry.repo) else { continue }
            let inUse = checkedOut(in: entry.repo)

            var wanted = entry.merged
            if includeGone { wanted += entry.gone }

            for branch in wanted {
                if isProtected(branch.name) || inUse.contains(branch.name) { failed += 1; continue }
                let ref = "refs/heads/\(branch.name)"
                guard refExists(ref, in: entry.repo) else { continue }

                var safe = false
                if branch.kind == .merged {
                    // O commit tem de estar dentro da base: nada se perde.
                    safe = WorktreeScanner.git(["merge-base", "--is-ancestor", ref, base], in: entry.repo).ok
                } else {
                    let track = WorktreeScanner.git(
                        ["for-each-ref", "--format=%(upstream:track)", ref], in: entry.repo)
                    safe = track.out == "[gone]"
                }
                guard safe else { failed += 1; continue }

                if WorktreeScanner.git(["branch", "-D", branch.name], in: entry.repo).ok {
                    removed += 1
                } else {
                    failed += 1
                }
            }

            if runGC {
                WorktreeScanner.git(["worktree", "prune"], in: entry.repo)
                WorktreeScanner.git(["gc", "--quiet"], in: entry.repo)
                let after = DiskOps.directorySize(entry.repo.appendingPathComponent(".git"))
                if entry.gitSize > after { freed += entry.gitSize - after }
            }
        }
        return (removed, failed, freed)
    }
}
