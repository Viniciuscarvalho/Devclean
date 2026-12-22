import XCTest
@testable import DevCleanCore

final class WorktreeTests: SandboxCase {
    private func worktree(_ repo: String, _ name: String) -> String {
        let path = home + "/Dev/wt-" + name
        git("worktree", "add", "-q", path, "-b", name, at: repo)
        return path
    }
    private func reason(_ repo: String, _ path: String) -> String? {
        WorktreeScanner.inspect(repo: repo, area: area).first { $0.path == path }?.keepReason
    }

    func testReasonsToKeep() throws {
        let repo = try makeRepo("p", ignoring: ".env\nnode_modules/\n.claude/\n")
        try write(repo + "/.env", "IGUAL=1")

        XCTAssertNil(reason(repo, worktree(repo, "limpa")))
        let dirty = worktree(repo, "suja"); try write(dirty + "/a.txt", "mudou")
        XCTAssertEqual(reason(repo, dirty), "alterações não commitadas")
        let new = worktree(repo, "nova"); try write(new + "/novo.txt")
        XCTAssertEqual(reason(repo, new), "alterações não commitadas")
        let local = worktree(repo, "local"); git("commit", "-q", "--allow-empty", "-m", "l", at: local)
        XCTAssertEqual(reason(repo, local), "commits que não estão em nenhum remoto")
        let locked = worktree(repo, "trancada"); git("worktree", "lock", locked, at: repo)
        XCTAssertEqual(reason(repo, locked), "bloqueada (git worktree lock)")

        let secret = worktree(repo, "segredo"); try write(secret + "/.env", "SEGREDO=1")
        XCTAssertEqual(reason(repo, secret), "arquivo ignorado pelo git que só existe aqui: .env")
        let notes = worktree(repo, "notas"); try write(notes + "/.claude/nota ação.md")
        XCTAssertEqual(reason(repo, notes), "arquivo ignorado pelo git que só existe aqui: .claude")
        let copy = worktree(repo, "copia"); try write(copy + "/.env", "IGUAL=1"); try write(copy + "/node_modules/x")
        XCTAssertNil(reason(repo, copy))

        let broken = worktree(repo, "quebrada")
        try write(git("rev-parse", "--git-dir", at: broken) + "/index", "lixo")
        XCTAssertEqual(reason(repo, broken), "o git não conseguiu ler o estado")
    }

    /// Um .env criado depois da varredura ainda segura a worktree.
    func testCheckedAgainBeforeRemoving() throws {
        let repo = try makeRepo("p", ignoring: ".env\n")
        let late = worktree(repo, "tarde"), clean = worktree(repo, "limpa")
        try age(late, days: 30); try age(clean, days: 30)
        var plan = CleanPlan()
        plan.add(worktrees: WorktreeScanner.inspect(repo: repo, area: area), minDays: 7)
        XCTAssertEqual(plan.worktrees.count, 2)
        try write(late + "/.env", "SEGREDO=1"); try age(late, days: 30)
        let result = Cleaner.run(plan, area: area, home: home)
        XCTAssertEqual(result.removed, 1); XCTAssertEqual(result.skippedActive, 1)
        XCTAssertTrue(exists(late + "/.env")); XCTAssertFalse(exists(clean)); XCTAssertTrue(exists(repo))
        XCTAssertTrue(git("branch", "--list", "limpa", at: repo).contains("limpa"), "a branch fica")
    }

    func testArtifactInsideRemovedWorktreeCountsOnce() throws {
        let repo = try makeRepo("p", ignoring: "node_modules/\n")
        let path = worktree(repo, "w"); try write(path + "/node_modules/f", kb: 64); try age(path, days: 30)
        let inner = path + "/node_modules"
        var plan = CleanPlan()
        plan.add([Item(path: inner, probe: ActivityProbe(path: inner))], minDays: 7)
        let trees = WorktreeScanner.inspect(repo: repo, area: area)
        plan.add(worktrees: trees, minDays: 7)
        XCTAssertEqual(plan.estimatedBytes, trees[0].size)
    }
}

final class BranchTests: SandboxCase {
    private let old = "2026-01-01T10:00:00"

    func testWhatIsOffered() throws {
        let repo = try makeRepo("p")
        for name in ["feita", "develop", "release/1.0", "emworktree", "a|b"] { git("branch", name, at: repo, date: old) }
        git("branch", "recente", at: repo)
        git("worktree", "add", "-q", home + "/Dev/w", "emworktree", at: repo)
        git("checkout", "-q", "-b", "trabalho", at: repo)
        git("commit", "-q", "--allow-empty", "-m", "só aqui", at: repo, date: old)
        git("checkout", "-q", "main", at: repo)
        let entry = try XCTUnwrap(BranchScanner.inspect(repo: repo))
        XCTAssertEqual(entry.base, "origin/main")
        XCTAssertEqual(entry.merged.map { $0.name }.sorted(), ["a|b", "feita"])
        XCTAssertEqual(entry.recent.map { $0.name }, ["recente"])
        XCTAssertTrue(entry.gone.isEmpty, "não mesclada nunca é oferecida")
    }

    func testGoneBranchSurvivesGCThroughTheBackup() throws {
        let repo = try makeRepo("p")
        let tree = git("rev-parse", "HEAD^{tree}", at: repo)
        let commit = git("commit-tree", tree, "-p", "HEAD", "-m", "squash", at: repo, date: old)
        git("branch", "it's", commit, at: repo, date: old)
        git("push", "-q", "-u", "origin", "it's", at: repo)
        git("push", "-q", "origin", "--delete", "it's", at: repo)
        git("fetch", "-q", "--prune", "origin", at: repo)
        try age(repo + "/.git/objects", days: 60)

        let entry = try XCTUnwrap(BranchScanner.inspect(repo: repo))
        XCTAssertTrue(BranchScanner.remove(entry, includeGone: false, runGC: false, area: area).removed.isEmpty)
        let outcome = BranchScanner.remove(entry, includeGone: true, runGC: true, area: area)
        XCTAssertEqual(outcome.removed.map { $0.name }, ["it's"])
        XCTAssertNotNil(outcome.gitSizeAfter)

        // O comando copiado pelo app, rodado por um shell de verdade.
        XCTAssertEqual(ProcessRunner.status(["/bin/sh", "-c", outcome.removed[0].restoreCommand]), 0)
        XCTAssertEqual(git("rev-parse", "it's", at: repo), commit)
    }

    func testBranchThatMovedAfterTheScanIsKept() throws {
        let repo = try makeRepo("p")
        git("branch", "feita", at: repo, date: old)
        let entry = try XCTUnwrap(BranchScanner.inspect(repo: repo))
        git("checkout", "-q", "feita", at: repo)
        git("commit", "-q", "--allow-empty", "-m", "novo", at: repo)
        git("checkout", "-q", "main", at: repo)
        let outcome = BranchScanner.remove(entry, includeGone: false, runGC: false, area: area)
        XCTAssertTrue(outcome.removed.isEmpty)
        XCTAssertEqual(outcome.kept.map { $0.name }, ["feita"])
    }
}
