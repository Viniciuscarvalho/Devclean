import Foundation

/// Um tipo de artefato de build encontrado dentro de um projeto.
/// `markers` existe por segurança: a pasta só é considerada artefato se, ao lado
/// dela, houver um arquivo que prove que aquilo é um projeto. Sem isso, nomes
/// genéricos como "build" ou "dist" poderiam ser código-fonte.
public struct ArtifactKind: Identifiable, Sendable {
    public let id: String
    public let dirName: String
    public let title: String
    public let detail: String
    public let symbol: String
    var markers: [String] = []          // nomes exatos no diretório do projeto
    var markerSuffixes: [String] = []   // sufixos, ex.: ".xcodeproj"
    public var defaultSelected: Bool = true

    func confirmed(by names: Set<String>) -> Bool {
        if markers.contains(where: { names.contains($0) }) { return true }
        if !markerSuffixes.isEmpty {
            return names.contains { name in markerSuffixes.contains { name.hasSuffix($0) } }
        }
        return false
    }
}

public struct ProjectArtifact: Identifiable, Hashable, Sendable {
    public let kind: String
    public let projectName: String
    /// `lastActivity` é a do PROJETO, não a do artefato: é o que diz se você ainda mexe nele.
    public let item: Item
    public var id: String { item.path }
}

/// Tudo o que uma varredura de projetos encontrou.
public struct ProjectReport: Sendable {
    public var artifacts: [ProjectArtifact] = []
    public var worktrees: [WorktreeInfo] = []
    public var branches: [RepoBranches] = []
    public init() {}
}

public enum ProjectScanner {
    public static let kinds: [ArtifactKind] = [
        ArtifactKind(id: "node_modules", dirName: "node_modules", title: "node_modules",
                     detail: "npm install recria", symbol: "shippingbox",
                     markers: ["package.json"]),
        ArtifactKind(id: "pods", dirName: "Pods", title: "Pods",
                     detail: "pod install recria", symbol: "cube.box",
                     markers: ["Podfile"]),
        ArtifactKind(id: "swiftbuild", dirName: ".build", title: ".build (SwiftPM)",
                     detail: "swift build recria", symbol: "swift",
                     markers: ["Package.swift"]),
        ArtifactKind(id: "gradlebuild", dirName: "build", title: "build (Gradle, Maven, CMake)",
                     detail: "recriado no próximo build", symbol: "hammer",
                     markers: ["build.gradle", "build.gradle.kts", "settings.gradle",
                               "settings.gradle.kts", "pom.xml", "CMakeLists.txt"]),
        ArtifactKind(id: "gradleproj", dirName: ".gradle", title: ".gradle do projeto",
                     detail: "estado local do Gradle", symbol: "leaf",
                     markers: ["build.gradle", "build.gradle.kts", "settings.gradle",
                               "settings.gradle.kts", "gradlew"]),
        ArtifactKind(id: "derived", dirName: "DerivedData", title: "DerivedData no projeto",
                     detail: "build local do Xcode", symbol: "wrench.and.screwdriver",
                     markerSuffixes: [".xcodeproj", ".xcworkspace"]),
        ArtifactKind(id: "next", dirName: ".next", title: ".next (Next.js)",
                     detail: "recriado no próximo build", symbol: "bolt",
                     markers: ["next.config.js", "next.config.ts", "next.config.mjs"]),
        ArtifactKind(id: "cargo", dirName: "target", title: "target (Rust)",
                     detail: "cargo build recria", symbol: "gearshape",
                     markers: ["Cargo.toml"]),
        ArtifactKind(id: "venv", dirName: ".venv", title: ".venv (Python)",
                     detail: "pip install recria", symbol: "chevron.left.slash.chevron.right",
                     markers: ["requirements.txt", "pyproject.toml", "setup.py"],
                     defaultSelected: false),
        ArtifactKind(id: "dist", dirName: "dist", title: "dist",
                     detail: "alguns repositórios versionam esta pasta", symbol: "tray.full",
                     markers: ["package.json"], defaultSelected: false),
    ]

    /// Nunca descemos por aqui: ou é pesado, ou não é lugar de projeto.
    static let skipDescent: Set<String> = [
        ".git", ".svn", ".hg", ".Trash", "Library", "Applications",
        "node_modules", "Pods", ".build", "DerivedData", ".venv", "vendor",
    ]
    static let artifactNames = Set(kinds.map { $0.dirName })

    struct Hit { let path: String; let kind: ArtifactKind; let project: String }

    /// Uma passada só pelas pastas: acha os artefatos E os repositórios git.
    static func walk(roots: [String], maxDepth: Int = 6, repoDepth: Int = 5) -> (hits: [Hit], repos: [String]) {
        var hits: [Hit] = []
        var repos: [String] = []
        var visited = Set<String>()
        var queue: [(path: String, depth: Int, insideRepo: Bool)] = []
        // A raiz pode ser um link; dali para baixo nenhum é seguido.
        for root in roots { if let real = FileTools.realPath(root) { queue.append((real, 0, false)) } }

        while let (dir, depth, wasInside) = queue.popLast() {
            guard visited.insert(dir).inserted else { continue }
            let entries = FileTools.entries(dir)
            let names = Set(entries.map { $0.name })
            var inside = wasInside

            // Repositório principal tem um DIRETÓRIO .git; worktree vinculada tem um arquivo.
            if !inside, entries.contains(where: { $0.name == ".git" && $0.kind == .directory }) {
                if depth <= repoDepth { repos.append(dir) }
                inside = true
            }
            var claimed = Set<String>()
            for kind in kinds where names.contains(kind.dirName) && kind.confirmed(by: names) {
                guard entries.contains(where: { $0.name == kind.dirName && $0.kind == .directory }) else { continue }
                hits.append(Hit(path: dir + "/" + kind.dirName, kind: kind, project: dir))
                claimed.insert(kind.dirName)
            }
            guard depth < maxDepth else { continue }
            for entry in entries where entry.kind == .directory {
                if claimed.contains(entry.name) || skipDescent.contains(entry.name) { continue }
                queue.append((dir + "/" + entry.name, depth + 1, inside))
            }
        }
        return (hits, repos.sorted())
    }

    /// Só os repositórios git principais, sem medir nada.
    public static func repos(in roots: [String]) -> [String] { walk(roots: roots).repos }

    private enum Part: Sendable {
        case artifact(ProjectArtifact)
        case repo([WorktreeInfo], RepoBranches?)
    }

    public static func scan(roots: [String], area: SafeArea, branchDays: Int = BranchScanner.minAgeDays)
        async -> ProjectReport {
        let found = walk(roots: roots)
        return await withTaskGroup(of: Part.self) { group in
            for hit in found.hits {
                group.addTask {
                    let probe = ActivityProbe(path: hit.project, skipping: artifactNames)
                    return .artifact(ProjectArtifact(
                        kind: hit.kind.id,
                        projectName: URL(fileURLWithPath: hit.project).lastPathComponent,
                        item: Item(path: hit.path, probe: probe)))
                }
            }
            for repo in found.repos {
                group.addTask {
                    .repo(WorktreeScanner.inspect(repo: repo, area: area),
                          BranchScanner.inspect(repo: repo, minDays: branchDays))
                }
            }
            var out = ProjectReport()
            for await part in group {
                switch part {
                case .artifact(let artifact): out.artifacts.append(artifact)
                case .repo(let trees, let branches):
                    out.worktrees += trees
                    if let branches = branches { out.branches.append(branches) }
                }
            }
            out.artifacts.sort { $0.item.size > $1.item.size }
            out.worktrees.sort { $0.size > $1.size }
            out.branches.sort { $0.repo < $1.repo }
            return out
        }
    }
}
