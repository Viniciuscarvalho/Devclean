import Foundation

/// Itens que não são "filhos de uma pasta fixa": são descobertos na hora.
/// Cada tipo é ligado a um Target pelo campo `custom`.
enum CustomItems {
    static let home = FileManager.default.homeDirectoryForCurrentUser

    static func items(_ kind: String) -> [Item] {
        switch kind {
        case "sparkle":
            return sparkle()
        case "claude-cli-versions":
            let dir = home.appendingPathComponent(".local/share/claude/versions", isDirectory: true)
            return oldVersions(in: dir, keep: 2)
        case "claude-app-versions":
            let base = home.appendingPathComponent("Library/Application Support/Claude", isDirectory: true)
            var list = oldVersions(in: base.appendingPathComponent("claude-code", isDirectory: true), keep: 2)
            list += oldVersions(in: base.appendingPathComponent("claude-code-vm", isDirectory: true), keep: 2)
            return list
        case "sim-idle":
            return idleSimulators()
        default:
            return []
        }
    }

    // MARK: - Sparkle

    /// Pacotes de atualização baixados pelo Sparkle (WhatsApp, Slack…):
    /// ~/Library/Caches/<app>/org.sparkle-project.Sparkle
    private static func sparkle() -> [Item] {
        let fm = FileManager.default
        let base = home.appendingPathComponent("Library/Caches", isDirectory: true)
        guard let apps = try? fm.contentsOfDirectory(at: base, includingPropertiesForKeys: nil) else {
            return []
        }
        var out: [Item] = []
        for app in apps {
            let dir = app.appendingPathComponent("org.sparkle-project.Sparkle", isDirectory: true)
            if fm.fileExists(atPath: dir.path) {
                out.append(Item(url: dir,
                                size: DiskOps.directorySize(dir),
                                lastActivity: deepActivity(dir)))
            }
        }
        return out
    }

    /// Atividade até 3 níveis abaixo (Installation/<id>/arquivo.zip).
    private static func deepActivity(_ url: URL) -> Date {
        let fm = FileManager.default
        var latest = DiskOps.lastActivity(url)
        guard let kids = try? fm.contentsOfDirectory(at: url, includingPropertiesForKeys: nil) else {
            return latest
        }
        for kid in kids {
            latest = max(latest, DiskOps.lastActivity(kid))
        }
        return latest
    }

    // MARK: - Versões antigas

    /// Em uma pasta cujos filhos são versões ("2.1.345"), devolve tudo menos as `keep` mais novas.
    /// Nomes que não têm formato de versão são ignorados.
    private static func oldVersions(in dir: URL, keep: Int) -> [Item] {
        let fm = FileManager.default
        guard let urls = try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil) else {
            return []
        }
        var versioned: [URL] = []
        for u in urls where isVersion(u.lastPathComponent) {
            versioned.append(u)
        }
        versioned.sort { newer($0.lastPathComponent, $1.lastPathComponent) }
        var out: [Item] = []
        for u in versioned.dropFirst(keep) {
            out.append(Item(url: u, size: DiskOps.directorySize(u), lastActivity: DiskOps.lastActivity(u)))
        }
        return out
    }

    private static func isVersion(_ name: String) -> Bool {
        let comps = name.split(separator: ".", omittingEmptySubsequences: false)
        if comps.isEmpty { return false }
        for comp in comps {
            if comp.isEmpty { return false }
            for ch in comp where !ch.isNumber { return false }
        }
        return true
    }

    private static func numbers(_ name: String) -> [Int] {
        var out: [Int] = []
        for comp in name.split(separator: ".") { out.append(Int(comp) ?? 0) }
        return out
    }

    /// true quando `a` é uma versão mais nova que `b`.
    static func newer(_ a: String, _ b: String) -> Bool {
        let pa = numbers(a)
        let pb = numbers(b)
        let count = max(pa.count, pb.count)
        for i in 0..<count {
            let x = i < pa.count ? pa[i] : 0
            let y = i < pb.count ? pb[i] : 0
            if x != y { return x > y }
        }
        return false
    }

    // MARK: - Simuladores parados

    /// Simuladores DESLIGADOS. A remoção é feita pelo `simctl delete`, nunca apagando a pasta à mão.
    /// A idade (30 dias) é aplicada pela política do Target.
    private static func idleSimulators() -> [Item] {
        guard let data = ProcessRunner.output(["/usr/bin/xcrun", "simctl", "list", "devices", "-j"]),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let groups = json["devices"] as? [String: Any] else { return [] }
        let base = home.appendingPathComponent("Library/Developer/CoreSimulator/Devices", isDirectory: true)
        let fm = FileManager.default
        var out: [Item] = []
        for (_, value) in groups {
            guard let list = value as? [[String: Any]] else { continue }
            for dev in list {
                guard let udid = dev["udid"] as? String,
                      let state = dev["state"] as? String, state == "Shutdown" else { continue }
                let dir = base.appendingPathComponent(udid, isDirectory: true)
                guard fm.fileExists(atPath: dir.path) else { continue }
                out.append(Item(url: dir,
                                size: DiskOps.directorySize(dir),
                                lastActivity: deepActivity(dir),
                                command: ["/usr/bin/xcrun", "simctl", "delete", udid]))
            }
        }
        return out
    }
}
