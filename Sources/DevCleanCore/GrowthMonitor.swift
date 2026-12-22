import Foundation

/// Um registro do devclean-watch: espaço livre e swap num instante.
public struct HistorySample: Identifiable, Sendable {
    public let date: Date
    public let freeKB: Int64
    public let swapMB: Int
    public let url: URL
    public var id: URL { url }
}

/// Uma pasta que cresceu entre dois registros.
public struct Grower: Identifiable, Sendable {
    public let path: String
    public let deltaKB: Int64
    public let nowKB: Int64
    public var id: String { path }
}

/// Lê o histórico gravado pelo devclean-watch.sh (em ~/.devclean/history) e instala o agendamento.
public enum GrowthMonitor {
    private static let home = FileManager.default.homeDirectoryForCurrentUser

    public static var historyDir: URL { home.appendingPathComponent(".devclean/history", isDirectory: true) }
    public static var installedScript: URL { home.appendingPathComponent(".devclean/bin/devclean-watch.sh") }
    public static var launchAgent: URL {
        home.appendingPathComponent("Library/LaunchAgents/dev.vinicius.devclean.watch.plist")
    }

    public static var watcherInstalled: Bool {
        FileManager.default.fileExists(atPath: launchAgent.path)
    }

    // MARK: - Registros

    /// Os `limit` registros mais recentes, do mais antigo para o mais novo.
    public static func samples(limit: Int) -> [HistorySample] {
        let fm = FileManager.default
        guard let urls = try? fm.contentsOfDirectory(at: historyDir, includingPropertiesForKeys: nil) else {
            return []
        }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyyMMdd-HHmmss"

        var all: [HistorySample] = []
        for url in urls where url.pathExtension == "tsv" {
            let stem = url.deletingPathExtension().lastPathComponent
            guard let date = formatter.date(from: stem), let head = header(url) else { continue }
            all.append(HistorySample(date: date, freeKB: head.free, swapMB: head.swap, url: url))
        }
        all.sort { $0.date < $1.date }
        return Array(all.suffix(limit))
    }

    /// Lê só o começo do arquivo: as linhas "#free_kb" e "#swap_mb".
    private static func header(_ url: URL) -> (free: Int64, swap: Int)? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        let data = handle.readData(ofLength: 256)
        guard let text = String(data: data, encoding: .utf8) else { return nil }
        var free: Int64?
        var swap = 0
        for line in text.split(separator: "\n") {
            let cols = line.split(separator: "\t")
            if cols.count != 2 { continue }
            if cols[0] == "#free_kb" { free = Int64(cols[1]) }
            if cols[0] == "#swap_mb" { swap = Int(cols[1]) ?? 0 }
        }
        guard let value = free else { return nil }
        return (value, swap)
    }

    // MARK: - O que cresceu

    /// Pastas que mais cresceram entre dois registros. Esconde a pasta-pai quando
    /// um filho já explica pelo menos 80% do crescimento.
    public static func growers(from a: HistorySample, to b: HistorySample,
                        minKB: Int64 = 200 * 1024) -> [Grower] {
        let old = load(a.url)
        let new = load(b.url)
        var delta: [String: Int64] = [:]
        for key in Set(old.keys).union(new.keys) {
            delta[key] = (new[key] ?? 0) - (old[key] ?? 0)
        }
        var out: [Grower] = []
        for (path, d) in delta where d >= minKB {
            let prefix = path + "/"
            var best: Int64 = 0
            for (other, otherDelta) in delta where other.hasPrefix(prefix) && otherDelta > best {
                best = otherDelta
            }
            if Double(best) < 0.8 * Double(d) {
                out.append(Grower(path: path, deltaKB: d, nowKB: new[path] ?? 0))
            }
        }
        out.sort { $0.deltaKB > $1.deltaKB }
        return Array(out.prefix(8))
    }

    /// Linhas "kb<TAB>caminho" de um registro.
    private static func load(_ url: URL) -> [String: Int64] {
        guard let text = try? String(contentsOf: url, encoding: .utf8) else { return [:] }
        var out: [String: Int64] = [:]
        for line in text.split(separator: "\n") where !line.hasPrefix("#") {
            guard let tab = line.firstIndex(of: "\t"),
                  let kb = Int64(line[line.startIndex..<tab]) else { continue }
            out[String(line[line.index(after: tab)...])] = kb
        }
        return out
    }

    // MARK: - Agendamento

    /// Copia o script de dentro do app para ~/.devclean/bin e agenda um registro por hora.
    /// Devolve uma mensagem de erro, ou nil se deu certo.
    public static func installWatcher() -> String? {
        guard let source = Bundle.main.url(forResource: "devclean-watch", withExtension: "sh") else {
            return "O script de monitoramento não está dentro do app. Recompile com build-app.sh."
        }
        let fm = FileManager.default
        do {
            try fm.createDirectory(at: installedScript.deletingLastPathComponent(),
                                   withIntermediateDirectories: true)
            if fm.fileExists(atPath: installedScript.path) {
                try fm.removeItem(at: installedScript)
            }
            try fm.copyItem(at: source, to: installedScript)
            try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: installedScript.path)
        } catch {
            return "Não consegui copiar o script para ~/.devclean/bin."
        }
        let code = ProcessRunner.status([installedScript.path, "install", "1"])
        return code == 0 ? nil : "Não consegui agendar o monitoramento (launchctl)."
    }
}
