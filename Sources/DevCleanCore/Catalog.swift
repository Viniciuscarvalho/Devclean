import Foundation

/// Idades mínimas e opções de uma limpeza. O app e a CLI usam o mesmo tipo.
public struct CleanSettings: Sendable {
    /// DerivedData, SwiftPM, CocoaPods, editores. 0 = qualquer idade.
    public var days = 7
    public var gradleDays = 30
    public var toolDays = 30
    public var simulatorDays = 30
    public init() {}
}

/// De onde vem a idade mínima de uma categoria.
public enum AgePolicy: Sendable {
    case global, gradle, tools, simulators
    case fixed(Int)      // idade mínima fixa, em dias
    case always          // ignora idade

    public func minDays(_ settings: CleanSettings) -> Int {
        switch self {
        case .global: return settings.days
        case .gradle: return settings.gradleDays
        case .tools: return settings.toolDays
        case .simulators: return settings.simulatorDays
        case .fixed(let n): return n
        case .always: return 0
        }
    }
}

/// Quais filhos diretos de uma pasta entram na categoria.
enum ChildFilter: Sendable {
    case all
    case prefixes([String])   // nome começa com um destes
    case versionLike          // "8.9", "8.12.1": caches por versão do Gradle

    func matches(_ name: String) -> Bool {
        switch self {
        case .all:
            return true
        case .prefixes(let list):
            return list.contains { name.hasPrefix($0) }
        case .versionLike:
            guard let first = name.first, first.isNumber else { return false }
            return name.allSatisfy { $0.isNumber || $0 == "." || $0 == "-" }
        }
    }
}

struct Root: Sendable {
    let path: String
    var filter: ChildFilter = .all
}

/// Um app que precisa estar fechado para o cache dele ser limpo.
public struct AppRef: Hashable, Sendable {
    public let name: String
    public let bundleID: String
    /// Argumentos do `pgrep`, para a CLI, que não tem AppKit.
    let pgrep: [String]

    /// Versão sem AppKit. O app usa NSRunningApplication.
    public static func isRunning(_ app: AppRef) -> Bool {
        ProcessRunner.status(["/usr/bin/pgrep"] + app.pgrep) == 0
    }

    static let xcode = AppRef(name: "Xcode", bundleID: "com.apple.dt.Xcode", pgrep: ["-x", "Xcode"])
    static let vscode = AppRef(name: "VS Code", bundleID: "com.microsoft.VSCode",
                               pgrep: ["-f", "Visual Studio Code.app/"])
    static let cursor = AppRef(name: "Cursor", bundleID: "com.todesktop.230313mzl4w4u92",
                               pgrep: ["-f", "Cursor.app/"])
    static let slack = AppRef(name: "Slack", bundleID: "com.tinyspeck.slackmacgap", pgrep: ["-f", "Slack.app/"])
    static let chrome = AppRef(name: "Chrome", bundleID: "com.google.Chrome", pgrep: ["-f", "Google Chrome.app/"])
}

/// Como uma categoria encontra o que remover.
enum Discovery: Sendable {
    /// Filhos diretos das pastas (as pastas em si ficam).
    case children([Root])
    /// Arquivos antigos em qualquer nível: em logs, a pasta vive e os arquivos velhos são lixo.
    case oldFiles([String])
    case sparkle(String)
    /// Pastas de versões; ficam as `keep` mais novas.
    case oldVersions([String], keep: Int)
    case idleSimulators(String)
    case command([String])
}

/// Uma categoria de limpeza.
public struct Target: Identifiable, Sendable {
    public let id: String
    public let title: String
    public let detail: String
    public let symbol: String
    let discovery: Discovery
    public var policy: AgePolicy = .global
    public var defaultSelected: Bool = true
    public var blockedBy: AppRef? = nil

    public var command: [String]? {
        if case .command(let args) = discovery { return args }
        return nil
    }
}

/// Pastas só para informar o tamanho; nunca são apagadas.
public struct InfoFolder: Identifiable, Sendable {
    public let id: String
    public let title: String
    public let path: String
    public var note: String? = nil
}

/// A lista única de categorias, usada pelo app e pela CLI.
public struct Catalog: Sendable {
    public let home: String
    public let targets: [Target]
    public let infoFolders: [InfoFolder]

    public init(home: String, keepVersions: Int = 2) {
        self.home = home
        targets = Catalog.makeTargets(home: home, keep: keepVersions)
        infoFolders = Catalog.makeInfoFolders(home: home)
    }

    public func target(_ id: String) -> Target? { targets.first { $0.id == id } }

    private static func makeTargets(home: String, keep: Int) -> [Target] {
        func r(_ path: String, _ filter: ChildFilter = .all) -> Root { Root(path: home + "/" + path, filter: filter) }
        func electron(_ app: String, _ dirs: [String]) -> Discovery {
            var list: [Root] = []
            for dir in dirs { list.append(r("Library/Application Support/\(app)/\(dir)")) }
            return .children(list)
        }
        let editorDirs = ["Cache", "CachedData", "CachedExtensionVSIXs", "Code Cache", "GPUCache"]
        let slackDirs = ["Cache", "Code Cache", "GPUCache", "Service Worker/CacheStorage"]
        let claudeDirs = ["Cache", "Code Cache", "GPUCache", "DawnGraphiteCache", "DawnWebGPUCache"]
        return [
        Target(id: "derived", title: "Xcode DerivedData",
               detail: "Artefatos de build. Recriados no próximo build.",
               symbol: "hammer", discovery: .children([r("Library/Developer/Xcode/DerivedData")]),
               blockedBy: .xcode),
        Target(id: "xcode-caches", title: "Caches do Xcode",
               detail: "Cache de documentação e do app Xcode.",
               symbol: "doc.text.magnifyingglass",
               discovery: .children([r("Library/Developer/Xcode/DocumentationCache"),
                       r("Library/Caches/com.apple.dt.Xcode"),
                       r("Library/Developer/CoreSimulator/Caches")])),
        Target(id: "simctl", title: "Simuladores obsoletos",
               detail: "xcrun simctl delete unavailable",
               symbol: "iphone", discovery: .command(["/usr/bin/xcrun", "simctl", "delete", "unavailable"])),
        Target(id: "sim-idle", title: "Simuladores parados há 30 dias",
               detail: "Desligados e sem uso. Removidos pelo simctl.",
               symbol: "iphone.slash", discovery: .idleSimulators(home),
               policy: .simulators, defaultSelected: false),
        Target(id: "packages", title: "SwiftPM e CocoaPods",
               detail: "Caches de pacotes. Baixados de novo quando preciso.",
               symbol: "shippingbox",
               discovery: .children([r("Library/Caches/org.swift.swiftpm"), r("Library/Caches/CocoaPods")])),

        // --- Gradle, em três partes: o custo de reconstruir é bem diferente ---
        Target(id: "gradle-build", title: "Gradle: build cache",
               detail: "build-cache, transforms e jars. Recriados no próximo build.",
               symbol: "leaf",
               discovery: .children([r(".gradle/caches",
                         .prefixes(["build-cache", "transforms", "jars-",
                                    "journal-", "kotlin-dsl", "kotlin-profile"]))]),
               policy: .always),
        Target(id: "gradle-old", title: "Gradle: versões antigas e daemon",
               detail: "Distribuições, JDKs e logs sem uso há mais de 30 dias.",
               symbol: "clock.arrow.circlepath",
               discovery: .children([r(".gradle/caches", .versionLike),
                       r(".gradle/wrapper/dists"),
                       r(".gradle/jdks"),
                       r(".gradle/daemon"),
                       r(".gradle/native")]),
               policy: .gradle),
        Target(id: "gradle-modules", title: "Gradle: dependências",
               detail: "modules-2. Rebaixadas no próximo build (pode demorar).",
               symbol: "arrow.down.circle",
               discovery: .children([r(".gradle/caches/modules-2")]),
               policy: .always, defaultSelected: false),

        Target(id: "npm", title: "npm",
               detail: "Cache do npm (~/.npm/_cacache).",
               symbol: "cube", discovery: .children([r(".npm/_cacache")]), policy: .always),
        Target(id: "brew", title: "Homebrew",
               detail: "Downloads com mais de 30 dias.",
               symbol: "mug", discovery: .children([r("Library/Caches/Homebrew")]), policy: .fixed(30)),
        Target(id: "tools", title: "pip, uv, Bun, Yarn e Cargo",
               detail: "Caches de pacotes sem uso há mais de 30 dias.",
               symbol: "archivebox",
               discovery: .children([r("Library/Caches/pip"), r(".cache/pip"), r(".cache/uv"),
                       r(".bun/install/cache"), r("Library/Caches/Yarn"),
                       r(".cargo/registry/cache"), r(".cargo/registry/src"),
                       r(".cargo/git/checkouts")]),
               policy: .tools),
        // Um item por app: cada um só é limpo com o próprio app fechado.
        Target(id: "vscode", title: "VS Code",
               detail: "Caches do Chromium e extensões baixadas.",
               symbol: "macwindow", discovery: electron("Code", editorDirs),
               blockedBy: .vscode),
        Target(id: "cursor", title: "Cursor",
               detail: "Caches do Chromium e extensões baixadas.",
               symbol: "macwindow", discovery: electron("Cursor", editorDirs),
               blockedBy: .cursor),
        Target(id: "slack", title: "Slack",
               detail: "Caches do Chromium.",
               symbol: "number", discovery: electron("Slack", slackDirs),
               blockedBy: .slack),
        Target(id: "chrome", title: "Chrome",
               detail: "Cache de páginas. Não toca em senhas nem histórico.",
               symbol: "globe", discovery: .children([r("Library/Caches/Google/Chrome")]),
               blockedBy: .chrome),
        Target(id: "logs", title: "Logs e relatórios de crash",
               detail: "Arquivos sem alteração há mais de 30 dias.",
               symbol: "doc.plaintext",
               discovery: .oldFiles([home + "/Library/Logs"]), policy: .tools),
        Target(id: "sparkle", title: "Atualizações baixadas (Sparkle)",
               detail: "Pacotes de update de WhatsApp, Slack e outros apps.",
               symbol: "arrow.down.app", discovery: .sparkle(home + "/Library/Caches"),
               policy: .fixed(1)),
        Target(id: "claude-cli", title: "Claude Code: versões antigas",
               detail: "Mantém as \(keep) mais novas (~/.local/share/claude).",
               symbol: "terminal", discovery: .oldVersions([home + "/.local/share/claude/versions"], keep: keep),
               policy: .fixed(3)),
        Target(id: "claude-appver", title: "App do Claude: versões antigas",
               detail: "claude-code e claude-code-vm. Mantém as \(keep) mais novas.",
               symbol: "shippingbox.circle", discovery: .oldVersions([home + "/Library/Application Support/Claude/claude-code",
                                        home + "/Library/Application Support/Claude/claude-code-vm"], keep: keep),
               policy: .fixed(3), defaultSelected: false),
        Target(id: "claude", title: "App do Claude",
               detail: "Caches do Chromium. Não toca em sessão nem configurações.",
               symbol: "bubble.left", discovery: electron("Claude", claudeDirs)),
        ]
    }

    private static func makeInfoFolders(home: String) -> [InfoFolder] {
        func h(_ path: String) -> String { home + "/" + path }
        return [
        InfoFolder(id: "archives", title: "Xcode Archives (builds para a App Store)",
                   path: h("Library/Developer/Xcode/Archives")),
        InfoFolder(id: "devsupport", title: "iOS DeviceSupport",
                   path: h("Library/Developer/Xcode/iOS DeviceSupport")),
        InfoFolder(id: "coresim", title: "CoreSimulator (dados dos simuladores)",
                   path: h("Library/Developer/CoreSimulator")),
        InfoFolder(id: "androidsdk", title: "Android SDK (system images)",
                   path: h("Library/Android/sdk/system-images")),
        InfoFolder(id: "avd", title: "Emuladores Android (AVDs)", path: h(".android/avd"),
                   note: "Só encolhe com Wipe Data no Device Manager do Android Studio."),
        InfoFolder(id: "claudevm", title: "VM do app Claude",
                   path: h("Library/Application Support/Claude/vm_bundles"),
                   note: "Gerenciada pelo app Claude. Não apague à mão."),
        InfoFolder(id: "maven", title: "Maven (~/.m2/repository)", path: h(".m2/repository")),
        InfoFolder(id: "konan", title: "Kotlin/Native (~/.konan)", path: h(".konan")),
        InfoFolder(id: "trash", title: "Lixeira", path: h(".Trash")),
        InfoFolder(id: "iosbackup", title: "Backups de iPhone e iPad",
                   path: h("Library/Application Support/MobileSync/Backup")),
        InfoFolder(id: "simruntimes", title: "Runtimes de simulador (/Library)",
                   path: "/Library/Developer/CoreSimulator"),
        InfoFolder(id: "dockerdesktop", title: "Docker Desktop",
                   path: h("Library/Containers/com.docker.docker")),
        InfoFolder(id: "hf", title: "Hugging Face", path: h(".cache/huggingface")),
        InfoFolder(id: "whisper", title: "Modelos Whisper", path: h("whisper-models")),
        InfoFolder(id: "claudehist", title: "Histórico do Claude Code", path: h(".claude/projects")),
        InfoFolder(id: "nvm", title: "Versões de Node (nvm)", path: h(".nvm/versions")),
        InfoFolder(id: "rustup", title: "Toolchains do Rust", path: h(".rustup/toolchains")),
        InfoFolder(id: "colima", title: "Colima (disco da VM Docker)", path: h(".colima")),
        InfoFolder(id: "ollama", title: "Ollama (modelos)", path: h(".ollama")),
        InfoFolder(id: "dotcache", title: "~/.cache", path: h(".cache")),
        ]
    }
}
