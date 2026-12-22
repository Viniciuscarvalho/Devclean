import Foundation

/// Um grupo de processos com o mesmo nome (ex.: vários "claude").
public struct MemoryProcess: Identifiable, Sendable {
    public let name: String
    public let count: Int
    public let rssKB: Int64
    public var id: String { name }
}

/// Uma ação que libera memória sem apagar nada. Sempre pede confirmação na interface.
public struct MemoryAction: Identifiable, Sendable {
    public let id: String
    public let title: String
    public let explain: String
    /// Padrão para `pgrep -f`: a ação só aparece se houver algo rodando.
    public let detect: String
    public let command: [String]
    public var path: String? = nil
}

public struct MemorySnapshot: Sendable {
    public var swapUsedMB: Double = 0
    public var swapTotalMB: Double = 0
    public var top: [MemoryProcess] = []
    public var applicable: [MemoryAction] = []
    public init() {}
}

public enum MemoryProbe {
    public static let actions: [MemoryAction] = [
        MemoryAction(id: "gradle", title: "Parar daemons do Gradle",
                     explain: "Encerra os processos Java do Gradle. O próximo build os inicia de novo; um build em andamento é interrompido.",
                     detect: "GradleDaemon",
                     command: ["/usr/bin/pkill", "-f", "GradleDaemon"]),
        MemoryAction(id: "simulators", title: "Desligar simuladores iOS",
                     explain: "Roda xcrun simctl shutdown all. Os apps abertos nos simuladores fecham.",
                     detect: "launchd_sim",
                     command: ["/usr/bin/xcrun", "simctl", "shutdown", "all"]),
        MemoryAction(id: "android", title: "Fechar emulador Android",
                     explain: "Encerra o emulador. Com Quick Boot ligado, o estado é salvo e ele volta rápido.",
                     detect: "qemu-system",
                     command: ["/usr/bin/pkill", "-f", "qemu-system"]),
        MemoryAction(id: "colima", title: "Parar o Colima",
                     explain: "Roda colima stop. Os containers param; imagens e volumes ficam.",
                     detect: "colima",
                     command: ["/usr/bin/env", "colima", "stop"],
                     path: ProcessRunner.toolPath),
        MemoryAction(id: "ollama", title: "Descarregar modelos do Ollama",
                     explain: "Encerra o processo que mantém o modelo na memória. Ele recarrega no próximo uso.",
                     detect: "ollama runner",
                     command: ["/usr/bin/pkill", "-f", "ollama runner"]),
    ]

    public static func snapshot() -> MemorySnapshot {
        var snap = MemorySnapshot()
        if let text = ProcessRunner.text(["/usr/sbin/sysctl", "-n", "vm.swapusage"]) {
            snap.swapUsedMB = megabytes(in: text, key: "used")
            snap.swapTotalMB = megabytes(in: text, key: "total")
        }
        snap.top = topProcesses(limit: 6)
        for action in actions where isRunning(action.detect) {
            snap.applicable.append(action)
        }
        return snap
    }

    public static func run(_ action: MemoryAction) -> Bool {
        ProcessRunner.status(action.command, environment: action.path.map { ["PATH": $0] } ?? [:]) == 0
    }

    private static func isRunning(_ pattern: String) -> Bool {
        ProcessRunner.status(["/usr/bin/pgrep", "-f", pattern]) == 0
    }

    /// Lê "used = 22832.00M" de "total = ...  used = ...  free = ...".
    private static func megabytes(in text: String, key: String) -> Double {
        guard let range = text.range(of: key + " = ") else { return 0 }
        let rest = text[range.upperBound...]
        let digits = rest.prefix { $0.isNumber || $0 == "." }
        let value = Double(String(digits)) ?? 0
        let unit = rest.dropFirst(digits.count).first
        if unit == "G" { return value * 1024 }
        if unit == "K" { return value / 1024 }
        return value
    }

    /// Maiores consumidores de memória, somando processos de mesmo nome.
    private static func topProcesses(limit: Int) -> [MemoryProcess] {
        guard let text = ProcessRunner.text(["/bin/ps", "-A", "-m", "-o", "pid=,rss=,comm="]) else {
            return []
        }
        var rss: [String: Int64] = [:]
        var count: [String: Int] = [:]
        for line in text.split(separator: "\n") {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            let parts = trimmed.split(separator: " ", maxSplits: 2, omittingEmptySubsequences: true)
            if parts.count < 3 { continue }
            guard Int(parts[0]) != nil, let kb = Int64(parts[1]) else { continue }
            let name = displayName(String(parts[2]))
            rss[name] = (rss[name] ?? 0) + kb
            count[name] = (count[name] ?? 0) + 1
        }
        var out: [MemoryProcess] = []
        for (name, kb) in rss {
            out.append(MemoryProcess(name: name, count: count[name] ?? 1, rssKB: kb))
        }
        out.sort { $0.rssKB > $1.rssKB }
        return Array(out.prefix(limit))
    }

    /// "/Applications/Claude.app/.../Claude Helper (Renderer).app/..." vira "Claude Helper (Renderer)".
    private static func displayName(_ command: String) -> String {
        let parts = command.split(separator: "/")
        var name = parts.last.map(String.init) ?? command
        for part in parts where part.hasSuffix(".app") {
            name = String(part.dropLast(4))
        }
        return name
    }
}
