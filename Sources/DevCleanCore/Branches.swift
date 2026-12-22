import Foundation

/// Uma branch local que pode sair sem perder trabalho.
public struct BranchCandidate: Identifiable, Hashable, Sendable {
    public enum Kind: String, Sendable {
        case merged   // o commit já está na branch base
        case gone     // o remoto foi apagado (típico de PR com squash)
    }
    public let name: String
    public let sha: String
    public let kind: Kind
    public var id: String { name }
}

/// Uma branch que acabou de ser apagada, com o necessário para trazê-la de volta.
public struct RemovedBranch: Identifiable, Hashable, Sendable {
    public let repo: String
    public let name: String
    public let sha: String
    public let kind: BranchCandidate.Kind
    public var id: String { repo + "#" + name }
    /// Comando pronto para o terminal, com aspas seguras.
    public var restoreCommand: String { "git -C \(quoted(repo)) branch \(quoted(name)) \(sha)" }
    private func quoted(_ text: String) -> String {
        "'" + text.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }
}

/// Branches locais removíveis de um projeto.
public struct RepoBranches: Identifiable, Hashable, Sendable {
    public let repo: String
    /// Ref usada na comparação: origin/main, origin/master ou main local.
    public let base: String
    public let merged: [BranchCandidate]
    public let gone: [BranchCandidate]
    /// Ficam porque foram atualizadas há pouco tempo.
    public let recent: [BranchCandidate]
    /// Tamanho da pasta .git, para ver o que o `git gc` pode ajudar.
    public let gitSize: Int64
    let minDays: Int
    public var id: String { repo }
    public var name: String { URL(fileURLWithPath: repo).lastPathComponent }

    public func candidates(includeGone: Bool) -> [BranchCandidate] { includeGone ? merged + gone : merged }
}

public struct BranchOutcome: Sendable {
    public var removed: [RemovedBranch] = []
    public var kept: [(name: String, reason: String)] = []
    /// Tamanho do .git depois do gc; nil se o gc não rodou.
    public var gitSizeAfter: Int64?
}

/// Só branches LOCAIS, nunca o remoto. Uma branch só sai se não for a atual, não estiver em nenhuma
/// worktree, não for protegida, já estiver dentro da base (ou, opt-in, tiver o remoto apagado)
/// e estiver parada há dias.
public enum BranchScanner {
    public static let minAgeDays = 14
    /// Por quantos dias o backup de uma branch removida fica em refs/devclean/backup.
    public static let backupDays = 30
    private static let backupPrefix = "refs/devclean/backup/"

    private static let protectedNames: Set<String> = [
        "main", "master", "develop", "development", "dev", "trunk", "staging", "production",
    ]
    static func isProtected(_ name: String) -> Bool {
        protectedNames.contains(name) || name.hasPrefix("release/") || name.hasPrefix("hotfix/")
    }

    private static func refExists(_ ref: String, in repo: String) -> Bool {
        Git.run(["rev-parse", "-q", "--verify", ref], in: repo).ok
    }

    /// Base da comparação: origin/HEAD, depois origin/main|master, depois main|master locais.
    static func baseRef(of repo: String) -> String? {
        let head = Git.run(["symbolic-ref", "--short", "-q", "refs/remotes/origin/HEAD"], in: repo)
        if head.ok, !head.out.isEmpty, refExists("refs/remotes/\(head.out)", in: repo) { return head.out }
        for name in ["main", "master"] {
            if refExists("refs/remotes/origin/\(name)", in: repo) { return "origin/\(name)" }
            if refExists("refs/heads/\(name)", in: repo) { return name }
        }
        return nil
    }

    /// Há quantos dias a branch mudou pela última vez. Usa o reflog: uma branch nova criada de um
    /// commit antigo teria só o commit como data, e pareceria velha.
    private static func idleDays(_ name: String, in repo: String) -> Int? {
        var stamp: TimeInterval?
        let reflog = Git.run(["reflog", "show", "--date=unix", "--format=%gd", "refs/heads/\(name)"], in: repo)
        if let first = Git.lines(reflog.out).first,
           let open = first.lastIndex(of: "{"), let close = first.lastIndex(of: "}"), open < close {
            stamp = TimeInterval(first[first.index(after: open)..<close])
        }
        if stamp == nil {
            stamp = TimeInterval(Git.run(["log", "-1", "--format=%ct", "refs/heads/\(name)"], in: repo).out)
        }
        guard let seconds = stamp else { return nil }
        return Int(Date().timeIntervalSince1970 - seconds) / 86_400
    }

    /// Nil se não há main/master para comparar, ou se o git não respondeu.
    public static func inspect(repo: String, minDays: Int = minAgeDays) -> RepoBranches? {
        guard let base = baseRef(of: repo), let trees = Git.worktrees(of: repo) else { return nil }
        let baseName = base.hasPrefix("origin/") ? String(base.dropFirst("origin/".count)) : base
        let inUse = Set(trees.map { $0.branch })
        let mergedOut = Git.run(["branch", "--merged", base, "--format=%(refname:short)"], in: repo)
        let mergedNames = Set(Git.lines(mergedOut.out))
        let format = "--format=%(refname:short)|%(upstream:track)|%(objectname:short)"
        let refs = Git.run(["for-each-ref", format, "refs/heads"], in: repo)

        var merged: [BranchCandidate] = []
        var gone: [BranchCandidate] = []
        var recent: [BranchCandidate] = []
        for line in Git.lines(refs.out) {
            // O nome pode conter "|"; os outros dois campos não.
            let parts = line.split(separator: "|", omittingEmptySubsequences: false).map(String.init)
            guard parts.count >= 3 else { continue }
            let name = parts.dropLast(2).joined(separator: "|")
            if name == baseName || isProtected(name) || inUse.contains(name) { continue }
            let kind: BranchCandidate.Kind
            if mergedNames.contains(name) {
                kind = .merged
            } else if parts[parts.count - 2] == "[gone]" {
                kind = .gone
            } else {
                continue
            }
            let candidate = BranchCandidate(name: name, sha: parts[parts.count - 1], kind: kind)
            guard let idle = idleDays(name, in: repo), idle >= minDays else { recent.append(candidate); continue }
            if kind == .merged { merged.append(candidate) } else { gone.append(candidate) }
        }
        return RepoBranches(repo: repo, base: base, merged: merged, gone: gone, recent: recent,
                            gitSize: FileTools.size(repo + "/.git"), minDays: minDays)
    }

    /// Backups: refs/devclean/backup/<epoch>-<hash>/<nome da branch>
    private static func expireBackups(in repo: String) {
        let limit = Int(Date().timeIntervalSince1970) - backupDays * 86_400
        for ref in Git.lines(Git.run(["for-each-ref", "--format=%(refname)", backupPrefix], in: repo).out) {
            let stamp = ref.dropFirst(backupPrefix.count).prefix { $0 != "-" }
            guard let seconds = Int(stamp), seconds < limit else { continue }
            Git.run(["update-ref", "-d", ref], in: repo)
        }
    }

    /// Por que esta branch não pode sair AGORA (o estado pode ter mudado desde a varredura).
    private static func blockReason(_ branch: BranchCandidate, entry: RepoBranches, inUse: Set<String>) -> String? {
        if isProtected(branch.name) { return "protegida" }
        if inUse.contains(branch.name) { return "está em uso" }
        let ref = "refs/heads/\(branch.name)"
        guard let idle = idleDays(branch.name, in: entry.repo), idle >= entry.minDays else {
            return "atualizada há pouco"
        }
        switch branch.kind {
        case .merged:
            let inside = Git.run(["merge-base", "--is-ancestor", ref, entry.base], in: entry.repo).ok
            return inside ? nil : "não está mais dentro de \(entry.base)"
        case .gone:
            let track = Git.run(["for-each-ref", "--format=%(upstream:track)", ref], in: entry.repo)
            return track.out == "[gone]" ? nil : "o remoto existe"
        }
    }

    /// Apaga as branches de um projeto. Antes, guarda cada commit em refs/devclean/backup:
    /// sem isso o gc poderia levá-lo embora e o hash mostrado não serviria para nada.
    public static func remove(_ entry: RepoBranches, includeGone: Bool, runGC: Bool,
                              area: SafeArea) -> BranchOutcome {
        var out = BranchOutcome()
        guard area.allowsContents(of: entry.repo), let trees = Git.worktrees(of: entry.repo) else {
            out.kept = entry.candidates(includeGone: includeGone).map { ($0.name, "projeto fora da área permitida ou ilegível") }
            return out
        }
        let inUse = Set(trees.map { $0.branch })
        expireBackups(in: entry.repo)

        for branch in entry.candidates(includeGone: includeGone) {
            let ref = "refs/heads/\(branch.name)"
            guard refExists(ref, in: entry.repo) else { continue }
            if let reason = blockReason(branch, entry: entry, inUse: inUse) {
                out.kept.append((branch.name, reason))
                continue
            }
            // O hash de agora, não o da varredura.
            let current = Git.run(["rev-parse", "--short", ref], in: entry.repo)
            let backup = "\(backupPrefix)\(Int(Date().timeIntervalSince1970))-\(current.out)/\(branch.name)"
            guard current.ok, Git.run(["update-ref", backup, ref], in: entry.repo).ok else {
                out.kept.append((branch.name, "não consegui guardar o backup"))
                continue
            }
            if Git.run(["branch", "-D", branch.name], in: entry.repo).ok {
                out.removed.append(RemovedBranch(repo: entry.repo, name: branch.name, sha: current.out, kind: branch.kind))
            } else {
                out.kept.append((branch.name, "o git recusou"))
            }
        }
        if runGC {
            Git.run(["worktree", "prune"], in: entry.repo)
            Git.run(["gc", "--quiet"], in: entry.repo)
            out.gitSizeAfter = FileTools.size(entry.repo + "/.git")
        }
        return out
    }
}
