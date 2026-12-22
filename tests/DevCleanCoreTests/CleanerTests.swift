import XCTest
@testable import DevCleanCore

final class CleanerTests: SandboxCase {
    private func item(_ path: String) -> Item { Item(path: home + "/" + path, probe: ActivityProbe(path: home + "/" + path)) }

    func testRemovesOnlyIdleItems() throws {
        try write("c/old/f", kb: 8); try write("c/new/f"); try age("c/old", days: 30)
        var plan = CleanPlan()
        plan.add([item("c/old"), item("c/new")], minDays: 7)
        XCTAssertEqual(plan.entries.count, 1)
        let result = Cleaner.run(plan, area: area, home: home)
        XCTAssertEqual(result.removed, 1)
        XCTAssertGreaterThanOrEqual(result.removedBytes, 8 * 1024)
        XCTAssertFalse(exists("c/old")); XCTAssertTrue(exists("c/new"))
    }

    func testItemUsedAfterTheScanIsKept() throws {
        try write("c/old/f"); try age("c/old", days: 30)
        var plan = CleanPlan()
        plan.add([item("c/old")], minDays: 7)
        try write("c/old/f", "mudou")
        let result = Cleaner.run(plan, area: area, home: home)
        XCTAssertEqual(result.skippedActive, 1)
        XCTAssertTrue(exists("c/old/f"))
    }

    func testNeverLeavesTheArea() throws {
        let outside = try write(base + "/outside/f")
        var plan = CleanPlan()
        plan.add([Item(path: outside, probe: ActivityProbe(path: outside)),
                  Item(path: home, probe: ActivityProbe(path: home))], minDays: 0)
        XCTAssertEqual(Cleaner.run(plan, area: area, home: home).failed, 2)
        XCTAssertTrue(exists(outside)); XCTAssertTrue(exists(home))
    }

    /// Apagar o primeiro artefato muda a data do projeto; o segundo não pode ficar para trás.
    func testTwoArtifactsOfTheSameProject() async throws {
        try write("Dev/app/package.json"); try write("Dev/app/node_modules/x/f"); try write("Dev/app/dist/f")
        try age("Dev/app", days: 30)
        let report = await ProjectScanner.scan(roots: [home + "/Dev"], area: area)
        XCTAssertEqual(report.artifacts.count, 2)
        var plan = CleanPlan()
        plan.add(report.artifacts.map { $0.item }, minDays: 7)
        XCTAssertEqual(Cleaner.run(plan, area: area, home: home).removed, 2)
        XCTAssertTrue(exists("Dev/app/package.json"))
    }
}

final class ProjectTests: SandboxCase {
    func testFolderNeedsAMarker() throws {
        try write("Dev/web/package.json"); try write("Dev/web/node_modules/f")
        try write("Dev/fotos/build/f"); try write("Dev/fotos/node_modules/f")
        let found = ProjectScanner.walk(roots: [home + "/Dev"])
        XCTAssertEqual(found.hits.map { $0.path }, [home + "/Dev/web/node_modules"])
    }

    func testReposAndArtifactsComeFromOneWalk() throws {
        let repo = try makeRepo("app", ignoring: "node_modules/\n")
        try write(repo + "/web/package.json"); try write(repo + "/web/node_modules/f")
        git("add", ".", at: repo); git("commit", "-qm", "web", at: repo); git("push", "-q", "origin", "main", at: repo)
        git("worktree", "add", "-q", home + "/Dev/wt", "-b", "w", at: repo)
        let found = ProjectScanner.walk(roots: [home + "/Dev"])
        XCTAssertEqual(found.repos, [repo], "worktree vinculada não é repositório principal")
        XCTAssertEqual(found.hits.map { $0.path }, [repo + "/web/node_modules"])
    }
}

final class MonitorTests: SandboxCase {
    func testParentIsHiddenWhenAChildExplainsTheGrowth() throws {
        let a = URL(fileURLWithPath: try write("a.tsv", "#free_kb\t10\n100\t/x\n100\t/x/y\n"))
        let b = URL(fileURLWithPath: try write("b.tsv", "#free_kb\t10\n900100\t/x\n900100\t/x/y\n"))
        func sample(_ url: URL) -> HistorySample { HistorySample(date: Date(), freeKB: 0, swapMB: 0, url: url) }
        XCTAssertEqual(GrowthMonitor.growers(from: sample(a), to: sample(b)).map { $0.path }, ["/x/y"])
    }
}
