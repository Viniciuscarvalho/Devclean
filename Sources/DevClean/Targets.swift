import Foundation

/// Como a idade do item decide se ele pode ser removido.
enum AgePolicy: Sendable {
    case global          // usa o seletor da interface (Tudo / 7 dias / 30 dias)
    case fixed(Int)      // idade mínima fixa, em dias
    case always          // ignora idade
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
    let url: URL
    var filter: ChildFilter = .all
}

/// Uma categoria de limpeza: remove os *filhos diretos* das pastas em `roots`
/// (as pastas em si são preservadas) ou executa um comando.
struct Target: Identifiable, Sendable {
    let id: String
    let title: String
    let detail: String
    let symbol: String
    let roots: [Root]
    var policy: AgePolicy = .global
    var defaultSelected: Bool = true
    var command: [String]? = nil
    var blockedByBundleID: String? = nil
    var blockedByName: String? = nil
    /// Descoberta dinâmica de itens (ver CustomItems). Substitui `roots`.
    var custom: String? = nil
}

/// Pastas só para informar o tamanho; o app nunca apaga estas.
struct InfoFolder: Identifiable, Sendable {
    let id: String
    let title: String
    let url: URL
    var note: String? = nil
}

enum Catalog {
    static let home = FileManager.default.homeDirectoryForCurrentUser

    private static func h(_ path: String) -> URL {
        home.appendingPathComponent(path, isDirectory: true)
    }

    private static func a(_ path: String) -> URL { URL(fileURLWithPath: path, isDirectory: true) }

    private static func r(_ path: String, _ filter: ChildFilter = .all) -> Root {
        Root(url: h(path), filter: filter)
    }

    /// Caches de um app Electron. Laço simples de propósito: expressões longas
    /// com flatMap e + costumam estourar o tempo do type-checker.
    private static func electron(_ app: String, _ dirs: [String]) -> [Root] {
        var list: [Root] = []
        for dir in dirs { list.append(Catalog.r("Library/Application Support/\(app)/\(dir)")) }
        return list
    }

    private static let editorDirs = ["Cache", "CachedData", "CachedExtensionVSIXs", "Code Cache", "GPUCache"]
    private static let slackDirs = ["Cache", "Code Cache", "GPUCache", "Service Worker/CacheStorage"]

    static let targets: [Target] = [
        Target(id: "derived", title: "Xcode DerivedData",
               detail: "Artefatos de build. Recriados no próximo build.",
               symbol: "hammer", roots: [r("Library/Developer/Xcode/DerivedData")],
               blockedByBundleID: "com.apple.dt.Xcode", blockedByName: "Xcode"),
        Target(id: "xcode-caches", title: "Caches do Xcode",
               detail: "Cache de documentação e do app Xcode.",
               symbol: "doc.text.magnifyingglass",
               roots: [r("Library/Developer/Xcode/DocumentationCache"),
                       r("Library/Caches/com.apple.dt.Xcode"),
                       r("Library/Developer/CoreSimulator/Caches")]),
        Target(id: "simctl", title: "Simuladores obsoletos",
               detail: "xcrun simctl delete unavailable",
               symbol: "iphone", roots: [],
               command: ["/usr/bin/xcrun", "simctl", "delete", "unavailable"]),
        Target(id: "sim-idle", title: "Simuladores parados há 30 dias",
               detail: "Desligados e sem uso. Removidos pelo simctl.",
               symbol: "iphone.slash", roots: [],
               policy: .fixed(30), defaultSelected: false, custom: "sim-idle"),
        Target(id: "packages", title: "SwiftPM e CocoaPods",
               detail: "Caches de pacotes. Baixados de novo quando preciso.",
               symbol: "shippingbox",
               roots: [r("Library/Caches/org.swift.swiftpm"), r("Library/Caches/CocoaPods")]),

        // --- Gradle, em três partes: o custo de reconstruir é bem diferente ---
        Target(id: "gradle-build", title: "Gradle: build cache",
               detail: "build-cache, transforms e jars. Recriados no próximo build.",
               symbol: "leaf",
               roots: [r(".gradle/caches",
                         .prefixes(["build-cache", "transforms", "jars-",
                                    "journal-", "kotlin-dsl", "kotlin-profile"]))],
               policy: .always),
        Target(id: "gradle-old", title: "Gradle: versões antigas e daemon",
               detail: "Distribuições, JDKs e logs sem uso há mais de 30 dias.",
               symbol: "clock.arrow.circlepath",
               roots: [r(".gradle/caches", .versionLike),
                       r(".gradle/wrapper/dists"),
                       r(".gradle/jdks"),
                       r(".gradle/daemon"),
                       r(".gradle/native")],
               policy: .fixed(30)),
        Target(id: "gradle-modules", title: "Gradle: dependências",
               detail: "modules-2. Rebaixadas no próximo build (pode demorar).",
               symbol: "arrow.down.circle",
               roots: [r(".gradle/caches/modules-2")],
               policy: .always, defaultSelected: false),

        Target(id: "npm", title: "npm",
               detail: "Cache do npm (~/.npm/_cacache).",
               symbol: "cube", roots: [r(".npm/_cacache")], policy: .always),
        Target(id: "brew", title: "Homebrew",
               detail: "Downloads com mais de 30 dias.",
               symbol: "mug", roots: [r("Library/Caches/Homebrew")], policy: .fixed(30)),
        Target(id: "tools", title: "pip, uv, Bun, Yarn e Cargo",
               detail: "Caches de pacotes sem uso há mais de 30 dias.",
               symbol: "archivebox",
               roots: [r("Library/Caches/pip"), r(".cache/pip"), r(".cache/uv"),
                       r(".bun/install/cache"), r("Library/Caches/Yarn"),
                       r(".cargo/registry/cache"), r(".cargo/registry/src"),
                       r(".cargo/git/checkouts")],
               policy: .fixed(30)),
        // Um item por app: cada um só é limpo com o próprio app fechado.
        Target(id: "vscode", title: "VS Code",
               detail: "Caches do Chromium e extensões baixadas.",
               symbol: "macwindow", roots: electron("Code", editorDirs),
               blockedByBundleID: "com.microsoft.VSCode", blockedByName: "VS Code"),
        Target(id: "cursor", title: "Cursor",
               detail: "Caches do Chromium e extensões baixadas.",
               symbol: "macwindow", roots: electron("Cursor", editorDirs),
               blockedByBundleID: "com.todesktop.230313mzl4w4u92", blockedByName: "Cursor"),
        Target(id: "slack", title: "Slack",
               detail: "Caches do Chromium.",
               symbol: "number", roots: electron("Slack", slackDirs),
               blockedByBundleID: "com.tinyspeck.slackmacgap", blockedByName: "Slack"),
        Target(id: "chrome", title: "Chrome",
               detail: "Cache de páginas. Não toca em senhas nem histórico.",
               symbol: "globe", roots: [r("Library/Caches/Google/Chrome")],
               blockedByBundleID: "com.google.Chrome", blockedByName: "Chrome"),
        Target(id: "logs", title: "Logs e relatórios de crash",
               detail: "Itens sem atividade há mais de 30 dias.",
               symbol: "doc.plaintext",
               roots: [r("Library/Logs")], policy: .fixed(30)),
        Target(id: "sparkle", title: "Atualizações baixadas (Sparkle)",
               detail: "Pacotes de update de WhatsApp, Slack e outros apps.",
               symbol: "arrow.down.app", roots: [],
               policy: .fixed(1), custom: "sparkle"),
        Target(id: "claude-cli", title: "Claude Code: versões antigas",
               detail: "Mantém as 2 mais novas (~/.local/share/claude).",
               symbol: "terminal", roots: [],
               policy: .fixed(3), custom: "claude-cli-versions"),
        Target(id: "claude-appver", title: "App do Claude: versões antigas",
               detail: "claude-code e claude-code-vm. Mantém as 2 mais novas.",
               symbol: "shippingbox.circle", roots: [],
               policy: .fixed(3), defaultSelected: false, custom: "claude-app-versions"),
        Target(id: "claude", title: "App do Claude",
               detail: "Caches do Chromium. Não toca em sessão nem configurações.",
               symbol: "bubble.left",
               roots: ["Cache", "Code Cache", "GPUCache", "DawnGraphiteCache", "DawnWebGPUCache"]
                   .map { r("Library/Application Support/Claude/\($0)") }),
    ]

    static let infoFolders: [InfoFolder] = [
        InfoFolder(id: "archives", title: "Xcode Archives (builds para a App Store)",
                   url: h("Library/Developer/Xcode/Archives")),
        InfoFolder(id: "devsupport", title: "iOS DeviceSupport",
                   url: h("Library/Developer/Xcode/iOS DeviceSupport")),
        InfoFolder(id: "coresim", title: "CoreSimulator (dados dos simuladores)",
                   url: h("Library/Developer/CoreSimulator")),
        InfoFolder(id: "androidsdk", title: "Android SDK (system images)",
                   url: h("Library/Android/sdk/system-images")),
        InfoFolder(id: "avd", title: "Emuladores Android (AVDs)", url: h(".android/avd"),
                   note: "Só encolhe com Wipe Data no Device Manager do Android Studio."),
        InfoFolder(id: "claudevm", title: "VM do app Claude",
                   url: h("Library/Application Support/Claude/vm_bundles"),
                   note: "Gerenciada pelo app Claude. Não apague à mão."),
        InfoFolder(id: "maven", title: "Maven (~/.m2/repository)", url: h(".m2/repository")),
        InfoFolder(id: "konan", title: "Kotlin/Native (~/.konan)", url: h(".konan")),
        InfoFolder(id: "trash", title: "Lixeira", url: h(".Trash")),
        InfoFolder(id: "iosbackup", title: "Backups de iPhone e iPad",
                   url: h("Library/Application Support/MobileSync/Backup")),
        InfoFolder(id: "simruntimes", title: "Runtimes de simulador (/Library)",
                   url: a("/Library/Developer/CoreSimulator")),
        InfoFolder(id: "dockerdesktop", title: "Docker Desktop",
                   url: h("Library/Containers/com.docker.docker")),
        InfoFolder(id: "hf", title: "Hugging Face", url: h(".cache/huggingface")),
        InfoFolder(id: "whisper", title: "Modelos Whisper", url: h("whisper-models")),
        InfoFolder(id: "claudehist", title: "Histórico do Claude Code", url: h(".claude/projects")),
        InfoFolder(id: "nvm", title: "Versões de Node (nvm)", url: h(".nvm/versions")),
        InfoFolder(id: "rustup", title: "Toolchains do Rust", url: h(".rustup/toolchains")),
        InfoFolder(id: "colima", title: "Colima (disco da VM Docker)", url: h(".colima")),
        InfoFolder(id: "ollama", title: "Ollama (modelos)", url: h(".ollama")),
        InfoFolder(id: "dotcache", title: "~/.cache", url: h(".cache")),
    ]
}
