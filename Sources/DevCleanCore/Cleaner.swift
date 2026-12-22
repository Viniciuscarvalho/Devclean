import Foundation

/// O que vai ser removido numa limpeza.
public struct CleanPlan: Sendable {
    public struct Entry: Sendable {
        public let item: Item
        let minDays: Int
    }
    public private(set) var entries: [Entry] = []
    public private(set) var commands: [[String]] = []
    public private(set) var worktrees: [WorktreeInfo] = []
    private(set) var worktreeDays = 0

    public init() {}

    public mutating func add(_ items: [Item], minDays: Int) {
        for item in items where item.isIdle(days: minDays) { entries.append(Entry(item: item, minDays: minDays)) }
    }

    public mutating func add(command: [String]) { commands.append(command) }

    public mutating func add(worktrees list: [WorktreeInfo], minDays: Int) {
        worktrees += list.filter { $0.isRemovable(days: minDays) }
        worktreeDays = minDays
    }

    /// O node_modules de uma worktree que vai sair inteira não conta duas vezes.
    public var effectiveEntries: [Entry] {
        if worktrees.isEmpty { return entries }
        let prefixes = worktrees.map { $0.path + "/" }
        return entries.filter { entry in !prefixes.contains { entry.item.path.hasPrefix($0) } }
    }

    public var estimatedBytes: Int64 {
        effectiveEntries.reduce(0) { $0 + $1.item.size } + worktrees.reduce(0) { $0 + $1.size }
    }

    public var isEmpty: Bool { entries.isEmpty && commands.isEmpty && worktrees.isEmpty }
}

public struct CleanResult: Sendable {
    /// Soma do tamanho do que foi removido.
    public var removedBytes: Int64 = 0
    /// Quanto o espaço livre do disco subiu de fato.
    public var gainedBytes: Int64 = 0
    public var removed = 0
    public var failed = 0
    /// Voltou a ser usado entre a varredura e a limpeza.
    public var skippedActive = 0
}

public enum CleanEvent: Sendable {
    case removed(path: String, size: Int64)
    case skipped(path: String, reason: String)
    case failed(path: String)
}

public enum Cleaner {
    /// Executa o plano. Só apaga dentro de `area` e confere a idade de cada item de novo.
    public static func run(_ plan: CleanPlan, area: SafeArea, home: String, measureGain: Bool = true,
                           report: (CleanEvent) -> Void = { _ in }) -> CleanResult {
        var result = CleanResult()
        let before = FileTools.freeBytes(at: home)

        // Confere tudo ANTES de apagar qualquer coisa: remover um node_modules muda a data
        // da pasta do projeto e faria os outros artefatos dele parecerem em uso.
        let now = Date()
        var ready: [Item] = []
        for entry in plan.effectiveEntries {
            let cutoff = now.addingTimeInterval(-Double(entry.minDays) * 86_400)
            if entry.minDays > 0 && entry.item.probe.latest() >= cutoff {
                result.skippedActive += 1
                report(.skipped(path: entry.item.path, reason: "voltou a ser usado"))
            } else {
                ready.append(entry.item)
            }
        }
        var trees: [WorktreeInfo] = []
        for tree in plan.worktrees {
            if let reason = WorktreeScanner.reasonToKeep(tree, minDays: plan.worktreeDays, area: area) {
                result.skippedActive += 1
                report(.skipped(path: tree.path, reason: reason))
            } else {
                trees.append(tree)
            }
        }

        func finish(_ ok: Bool, _ path: String, _ size: Int64) {
            if ok {
                result.removed += 1
                result.removedBytes += size
                report(.removed(path: path, size: size))
            } else {
                result.failed += 1
                report(.failed(path: path))
            }
        }

        for item in ready {
            guard area.contains(item.path) else { finish(false, item.path, 0); continue }
            if let command = item.command {
                finish(ProcessRunner.status(command) == 0, item.path, item.size)
            } else {
                finish((try? FileManager.default.removeItem(atPath: item.path)) != nil, item.path, item.size)
            }
        }
        var repos = Set<String>()
        for tree in trees {
            // Sem --force: o git recusa sozinho se achar algo que valha guardar.
            finish(Git.run(["worktree", "remove", tree.path], in: tree.repo).ok, tree.path, tree.size)
            repos.insert(tree.repo)
        }
        for repo in repos { Git.run(["worktree", "prune"], in: repo) }
        for command in plan.commands where ProcessRunner.status(command) != 0 {
            result.failed += 1
            report(.failed(path: command.joined(separator: " ")))
        }

        if measureGain { result.gainedBytes = gain(since: before, expecting: result.removedBytes, home: home) }
        return result
    }

    /// Quanto o espaço livre subiu. O APFS devolve o espaço com um pequeno atraso.
    public static func gain(since before: Int64, expecting removed: Int64, home: String) -> Int64 {
        var gained: Int64 = 0
        for _ in 0..<8 {
            gained = max(0, FileTools.freeBytes(at: home) - before)
            if removed < 50_000_000 || gained >= removed / 10 * 9 { break }
            Thread.sleep(forTimeInterval: 0.25)
        }
        return gained
    }
}
