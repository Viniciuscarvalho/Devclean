import Foundation

/// Algo que pode ser removido, já medido.
public struct Item: Identifiable, Hashable, Sendable {
    public let path: String
    public let size: Int64
    public let lastActivity: Date
    /// Como conferir a atividade de novo na hora de apagar.
    let probe: ActivityProbe
    /// Quando preenchido, a remoção é feita por este comando (ex.: simctl delete).
    var command: [String]? = nil
    public var id: String { path }

    init(path: String, probe: ActivityProbe, command: [String]? = nil) {
        self.path = path
        self.size = FileTools.size(path)
        self.probe = probe
        self.lastActivity = probe.latest()
        self.command = command
    }

    /// Parado há pelo menos `days` dias? 0 = qualquer idade.
    public func isIdle(days: Int, now: Date = Date()) -> Bool {
        days == 0 || lastActivity < now.addingTimeInterval(-Double(days) * 86_400)
    }
}

/// O que uma categoria encontrou.
public struct TargetScan: Sendable {
    public var items: [Item] = []
    /// Falso quando a ferramenta nem existe nesta máquina (ex.: Chrome não instalado).
    public var present = false
    public init() {}
}

public enum Scanner {
    /// Mede todas as categorias em paralelo.
    public static func scan(_ catalog: Catalog) async -> [String: TargetScan] {
        await withTaskGroup(of: (String, TargetScan).self) { group in
            for target in catalog.targets {
                group.addTask { (target.id, scan(target, home: catalog.home)) }
            }
            var out: [String: TargetScan] = [:]
            for await (id, result) in group { out[id] = result }
            return out
        }
    }

    public static func measure(_ folders: [InfoFolder]) async -> [String: Int64] {
        await withTaskGroup(of: (String, Int64).self) { group in
            for folder in folders { group.addTask { (folder.id, FileTools.size(folder.path)) } }
            var out: [String: Int64] = [:]
            for await (id, size) in group { out[id] = size }
            return out
        }
    }

    public static func scan(_ target: Target, home: String) -> TargetScan {
        let area = SafeArea([home])
        var out = TargetScan()
        switch target.discovery {
        case .children(let roots):
            for root in roots where area.allowsContents(of: root.path) {
                out.present = true
                for entry in FileTools.entries(root.path) where root.filter.matches(entry.name) {
                    let path = root.path + "/" + entry.name
                    out.items.append(Item(path: path, probe: ActivityProbe(path: path)))
                }
            }
        case .oldFiles(let dirs):
            for dir in dirs where area.allowsContents(of: dir) {
                out.present = true
                for path in FileTools.files(under: dir) {
                    out.items.append(Item(path: path, probe: ActivityProbe(path: path, depth: 0)))
                }
            }
        case .sparkle(let caches):
            // ~/Library/Caches/<app>/org.sparkle-project.Sparkle/Installation/<id>/arquivo.zip
            guard area.allowsContents(of: caches) else { break }
            for app in FileTools.entries(caches) where app.kind == .directory {
                let path = caches + "/" + app.name + "/org.sparkle-project.Sparkle"
                guard FileTools.isDirectory(path) else { continue }
                out.present = true
                out.items.append(Item(path: path, probe: ActivityProbe(path: path, depth: 3)))
            }
        case .oldVersions(let dirs, let keep):
            for dir in dirs where area.allowsContents(of: dir) {
                out.present = true
                for name in Versions.old(FileTools.entries(dir).map { $0.name }, keep: keep) {
                    let path = dir + "/" + name
                    out.items.append(Item(path: path, probe: ActivityProbe(path: path)))
                }
            }
        case .idleSimulators(let home):
            out = idleSimulators(home: home)
        case .command(let args):
            out.present = FileManager.default.isExecutableFile(atPath: args[0])
        }
        return out
    }

    /// Simuladores DESLIGADOS. A remoção é pelo `simctl delete`, nunca apagando a pasta à mão.
    private static func idleSimulators(home: String) -> TargetScan {
        var out = TargetScan()
        guard let data = ProcessRunner.output(["/usr/bin/xcrun", "simctl", "list", "devices", "-j"]) else { return out }
        out.present = true
        for udid in shutdownDevices(data) {
            let path = home + "/Library/Developer/CoreSimulator/Devices/" + udid
            guard FileTools.isDirectory(path) else { continue }
            out.items.append(Item(path: path, probe: ActivityProbe(path: path, depth: 3),
                                  command: ["/usr/bin/xcrun", "simctl", "delete", udid]))
        }
        return out
    }

    static func shutdownDevices(_ json: Data) -> [String] {
        struct Device: Decodable { let udid: String; let state: String }
        struct Listing: Decodable { let devices: [String: [Device]] }
        guard let listing = try? JSONDecoder().decode(Listing.self, from: json) else { return [] }
        var out: [String] = []
        for list in listing.devices.values {
            for device in list where device.state == "Shutdown" { out.append(device.udid) }
        }
        return out.sorted()
    }
}

/// Nomes no formato "2.1.345".
enum Versions {
    static func parse(_ name: String) -> [Int]? {
        var out: [Int] = []
        for part in name.split(separator: ".", omittingEmptySubsequences: false) {
            guard !part.isEmpty, part.allSatisfy({ $0.isASCII && $0.isNumber }), let n = Int(part) else { return nil }
            out.append(n)
        }
        return out
    }

    static func isNewer(_ a: [Int], _ b: [Int]) -> Bool {
        for i in 0..<max(a.count, b.count) {
            let x = i < a.count ? a[i] : 0
            let y = i < b.count ? b[i] : 0
            if x != y { return x > y }
        }
        return false
    }

    /// Tudo menos as `keep` mais novas. O que não parece versão é ignorado.
    static func old(_ names: [String], keep: Int) -> [String] {
        var parsed: [(name: String, version: [Int])] = []
        for name in names {
            if let version = parse(name) { parsed.append((name, version)) }
        }
        parsed.sort { isNewer($0.version, $1.version) }
        return parsed.dropFirst(max(keep, 1)).map { $0.name }
    }
}
