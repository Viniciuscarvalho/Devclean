import XCTest
@testable import DevCleanCore

/// HOME descartável com atalhos para criar arquivos velhos e repositórios.
class SandboxCase: XCTestCase {
    var base = ""
    var home: String { base + "/home" }
    var area: SafeArea { SafeArea([home]) }

    override func setUpWithError() throws {
        let raw = NSTemporaryDirectory() + "devclean-" + UUID().uuidString
        try FileManager.default.createDirectory(atPath: raw + "/home", withIntermediateDirectories: true)
        base = try XCTUnwrap(FileTools.realPath(raw))
    }

    override func tearDownWithError() throws { try FileManager.default.removeItem(atPath: base) }

    @discardableResult
    func write(_ path: String, _ text: String = "x", kb: Int = 0) throws -> String {
        let full = path.hasPrefix("/") ? path : home + "/" + path
        try FileManager.default.createDirectory(atPath: (full as NSString).deletingLastPathComponent,
                                                withIntermediateDirectories: true)
        let data = kb > 0 ? Data(repeating: 1, count: kb * 1024) : Data(text.utf8)
        try data.write(to: URL(fileURLWithPath: full))
        return full
    }

    /// Envelhece um caminho e tudo dentro dele.
    func age(_ path: String, days: Double) throws {
        let full = path.hasPrefix("/") ? path : home + "/" + path
        let date = Date().addingTimeInterval(-days * 86_400)
        let inner = FileManager.default.enumerator(atPath: full)?.allObjects as? [String] ?? []
        for item in inner.map({ full + "/" + $0 }) + [full] where FileTools.info(item)?.kind != .link {
            try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: item)
        }
    }

    func exists(_ path: String) -> Bool { FileTools.info(path.hasPrefix("/") ? path : home + "/" + path) != nil }

    @discardableResult
    func git(_ args: String..., at repo: String, date: String? = nil) -> String {
        var env = ["GIT_CONFIG_GLOBAL": "/dev/null", "GIT_AUTHOR_NAME": "t", "GIT_AUTHOR_EMAIL": "t@t",
                   "GIT_COMMITTER_NAME": "t", "GIT_COMMITTER_EMAIL": "t@t"]
        if let date = date { env["GIT_AUTHOR_DATE"] = date; env["GIT_COMMITTER_DATE"] = date }
        guard let out = ProcessRunner.text(["/usr/bin/git", "-C", repo] + args, environment: env) else {
            XCTFail("git \(args.joined(separator: " ")) falhou")
            return ""
        }
        return out.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Repositório com um commit na main, já enviado a um remoto local.
    func makeRepo(_ name: String, ignoring: String = "") throws -> String {
        let repo = home + "/Dev/" + name
        try write(repo + "/a.txt")
        try write(repo + "/.gitignore", ignoring)
        try FileManager.default.createDirectory(atPath: base + "/\(name).git", withIntermediateDirectories: true)
        git("init", "-q", "--bare", at: base + "/\(name).git")
        git("init", "-q", at: repo)
        git("checkout", "-q", "-b", "main", at: repo)
        git("add", ".", at: repo)
        git("commit", "-qm", "um", at: repo)
        git("remote", "add", "origin", base + "/\(name).git", at: repo)
        git("push", "-q", "origin", "main", at: repo)
        return repo
    }
}
