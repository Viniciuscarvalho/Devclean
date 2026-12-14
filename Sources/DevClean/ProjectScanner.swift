import Foundation

/// Um tipo de artefato de build encontrado dentro de um projeto.
/// `markers` existe por segurança: a pasta só é considerada artefato se, ao lado
/// dela, houver um arquivo que prove que aquilo é um projeto. Sem isso, nomes
/// genéricos como "build" ou "dist" poderiam ser código-fonte.
struct ArtifactKind: Identifiable, Sendable {
    let id: String
    let dirName: String
    let title: String
    let detail: String
    let symbol: String
    var markers: [String] = []          // nomes exatos no diretório do projeto
    var markerSuffixes: [String] = []   // sufixos, ex.: ".xcodeproj"
    var defaultSelected: Bool = true

    func confirmed(by names: Set<String>) -> Bool {
        if markers.contains(where: { names.contains($0) }) { return true }
        if !markerSuffixes.isEmpty {
            return names.contains { name in markerSuffixes.contains { name.hasSuffix($0) } }
        }
        return false
    }
}

struct ProjectArtifact: Identifiable, Hashable, Sendable {
    let url: URL
    let kind: String
    let projectName: String
    let size: Int64
    /// Última atividade do projeto (não do artefato): é o que diz se você ainda mexe nele.
    let projectActivity: Date
    var id: URL { url }
}

enum ProjectScanner {
    static let kinds: [ArtifactKind] = [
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

    /// Caminha pelas pastas-raiz e devolve os artefatos encontrados, já medidos.
    static func scan(roots: [URL], maxDepth: Int = 6) async -> [ProjectArtifact] {
        let fm = FileManager.default
        var hits: [(url: URL, kind: ArtifactKind, project: URL)] = []
        var queue: [(URL, Int)] = roots.map { ($0, 0) }
        var visited = Set<String>()

        while let (dir, depth) = queue.popLast() {
            guard visited.insert(dir.standardizedFileURL.path).inserted else { continue }
            guard let entries = try? fm.contentsOfDirectory(
                at: dir,
                includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey],
                options: []) else { continue }

            let names = Set(entries.map { $0.lastPathComponent })
            var claimed = Set<String>()

            for kind in kinds where names.contains(kind.dirName) && kind.confirmed(by: names) {
                let url = dir.appendingPathComponent(kind.dirName, isDirectory: true)
                let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
                guard values?.isDirectory == true, values?.isSymbolicLink != true else { continue }
                hits.append((url, kind, dir))
                claimed.insert(kind.dirName)
            }

            guard depth < maxDepth else { continue }
            for entry in entries {
                let name = entry.lastPathComponent
                if claimed.contains(name) || skipDescent.contains(name) { continue }
                let values = try? entry.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
                guard values?.isDirectory == true, values?.isSymbolicLink != true else { continue }
                queue.append((entry, depth + 1))
            }
        }

        // Medir é a parte cara; vai em paralelo.
        let artifactNames = Set(kinds.map { $0.dirName })
        return await withTaskGroup(of: ProjectArtifact.self) { group in
            for hit in hits {
                group.addTask {
                    ProjectArtifact(
                        url: hit.url,
                        kind: hit.kind.id,
                        projectName: hit.project.lastPathComponent,
                        size: DiskOps.directorySize(hit.url),
                        projectActivity: DiskOps.lastActivity(hit.project,
                                                              skippingChildren: artifactNames))
                }
            }
            var out: [ProjectArtifact] = []
            for await artifact in group { out.append(artifact) }
            return out.sorted { $0.size > $1.size }
        }
    }
}
