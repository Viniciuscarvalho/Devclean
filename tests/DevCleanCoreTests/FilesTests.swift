import XCTest
@testable import DevCleanCore

final class FilesTests: SandboxCase {
    func testSizeCountsHardLinksOnceAndNeverFollowsLinks() throws {
        let file = try write("d/big", kb: 256)
        let alone = FileTools.size(home + "/d")
        XCTAssertGreaterThanOrEqual(alone, 256 * 1024)
        try FileManager.default.linkItem(atPath: file, toPath: home + "/d/again")
        try write(base + "/outside/huge", kb: 1024)
        try FileManager.default.createSymbolicLink(atPath: home + "/d/link", withDestinationPath: base + "/outside")
        XCTAssertLessThan(FileTools.size(home + "/d"), alone + 64 * 1024)
    }

    func testSafeArea() throws {
        try write("in/x"); try write(base + "/homeX/x"); try write(base + "/outside/x")
        XCTAssertTrue(area.contains(home + "/in"))
        XCTAssertFalse(area.contains(home), "nunca a própria HOME")
        XCTAssertFalse(area.contains(home + "/in/.."))
        XCTAssertFalse(area.contains(home + "/../outside/x"))
        XCTAssertFalse(area.contains(base + "/homeX/x"), "prefixo parecido não é dentro")
        XCTAssertFalse(area.contains("/"))
        XCTAssertFalse(SafeArea(["/"]).contains(home + "/in"), "a raiz do disco nunca é área válida")
    }

    /// Um cache movido para fora por link simbólico não é medido nem apagado.
    func testLinkedCacheOutsideHomeIsLeftAlone() async throws {
        let victim = try write(base + "/outside/App-x/f")
        try age(base + "/outside", days: 90)
        try FileManager.default.createDirectory(atPath: home + "/Library/Developer/Xcode", withIntermediateDirectories: true)
        let link = home + "/Library/Developer/Xcode/DerivedData"
        try FileManager.default.createSymbolicLink(atPath: link, withDestinationPath: base + "/outside")
        XCTAssertFalse(area.contains(link + "/App-x"))
        let scan = Scanner.scan(try XCTUnwrap(Catalog(home: home).target("derived")), home: home)
        XCTAssertTrue(scan.items.isEmpty)
        XCTAssertTrue(exists(victim))
    }

    func testActivityLooksTwoLevelsDownAndSkipsArtifacts() throws {
        try write("p/Logs/Build/today"); try write("p/node_modules/new")
        try age("p", days: 30)
        XCTAssertLessThan(ActivityProbe(path: home + "/p").latest(), Date().addingTimeInterval(-29 * 86_400))
        try FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: home + "/p/node_modules/new")
        XCTAssertLessThan(ActivityProbe(path: home + "/p", skipping: ["node_modules"]).latest(),
                          Date().addingTimeInterval(-29 * 86_400))
        try FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: home + "/p/Logs/Build")
        XCTAssertGreaterThan(ActivityProbe(path: home + "/p").latest(), Date().addingTimeInterval(-60))
    }
}

final class CatalogTests: SandboxCase {
    func testMissingToolsAreNotPresent() throws {
        let catalog = Catalog(home: home)
        XCTAssertFalse(Scanner.scan(try XCTUnwrap(catalog.target("chrome")), home: home).present)
        try write("Library/Caches/Google/Chrome/Default/f")
        XCTAssertTrue(Scanner.scan(try XCTUnwrap(catalog.target("chrome")), home: home).present)
    }

    func testIdsAreUniqueAndBrowsersNeedToBeClosed() {
        let catalog = Catalog(home: home)
        XCTAssertEqual(Set(catalog.targets.map { $0.id }).count, catalog.targets.count)
        for id in ["derived", "vscode", "cursor", "slack", "chrome"] {
            XCTAssertNotNil(catalog.target(id)?.blockedBy, id)
        }
        for id in ["gradle-modules", "sim-idle", "claude-appver"] {
            XCTAssertEqual(catalog.target(id)?.defaultSelected, false, id)
        }
    }

    func testGradlePartsDoNotOverlap() throws {
        for dir in ["build-cache-1", "8.5", "modules-2/files-2.1", "outra"] { try write(".gradle/caches/\(dir)/f") }
        let catalog = Catalog(home: home)
        func names(_ id: String) -> [String] {
            Scanner.scan(catalog.target(id)!, home: home).items.map { ($0.path as NSString).lastPathComponent }
        }
        XCTAssertEqual(names("gradle-build"), ["build-cache-1"])
        XCTAssertEqual(names("gradle-old"), ["8.5"])
        XCTAssertEqual(names("gradle-modules"), ["files-2.1"])
    }

    func testVersionsCompareAsNumbers() {
        XCTAssertEqual(Versions.old(["2.1.99", "2.1.345", "leia-me", "2.1.100", "2.1"], keep: 2), ["2.1.99", "2.1"])
        XCTAssertEqual(Versions.old(["1.0", "2.0"], keep: 0), ["1.0"], "sempre fica ao menos a mais nova")
    }

    func testOnlyShutdownSimulators() {
        let json = #"{"devices":{"iOS":[{"udid":"A","state":"Booted","name":"x"},{"udid":"B","state":"Shutdown"}]}}"#
        XCTAssertEqual(Scanner.shutdownDevices(Data(json.utf8)), ["B"])
        XCTAssertEqual(Scanner.shutdownDevices(Data("lixo".utf8)), [])
    }

    func testOldLogsGoFileByFile() throws {
        try write("Library/Logs/App/old.log"); try write("Library/Logs/App/new.log")
        try age("Library/Logs/App/old.log", days: 60)
        let scan = Scanner.scan(Catalog(home: home).target("logs")!, home: home)
        XCTAssertEqual(scan.items.filter { $0.isIdle(days: 30) }.map { $0.path }, [home + "/Library/Logs/App/old.log"])
    }
}
