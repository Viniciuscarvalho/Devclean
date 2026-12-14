import Foundation

struct Item: Identifiable, Hashable, Sendable {
    let url: URL
    let size: Int64
    /// Última atividade: maior data de modificação entre o item, seus filhos e netos.
    let lastActivity: Date
    /// Quando preenchido, o item é removido por este comando (ex.: simctl delete) e não apagando a pasta.
    var command: [String]? = nil
    var id: URL { url }
}

/// Operações de disco. Tudo aqui é síncrono e sem estado; é chamado fora da main thread.
enum DiskOps {
    private static let sizeKeys: Set<URLResourceKey> =
        [.totalFileAllocatedSizeKey, .fileAllocatedSizeKey, .isRegularFileKey]

    static func directorySize(_ url: URL) -> Int64 {
        let fm = FileManager.default
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: url.path, isDirectory: &isDir) else { return 0 }

        func allocated(_ u: URL) -> Int64 {
            let v = try? u.resourceValues(forKeys: sizeKeys)
            return Int64(v?.totalFileAllocatedSize ?? v?.fileAllocatedSize ?? 0)
        }
        if !isDir.boolValue { return allocated(url) }

        guard let en = fm.enumerator(at: url,
                                     includingPropertiesForKeys: Array(sizeKeys),
                                     options: [],
                                     errorHandler: { _, _ in true }) else { return 0 }
        var total: Int64 = 0
        for case let u as URL in en {
            let v = try? u.resourceValues(forKeys: sizeKeys)
            if v?.isRegularFile == true {
                total += Int64(v?.totalFileAllocatedSize ?? v?.fileAllocatedSize ?? 0)
            }
        }
        return total
    }

    /// A pasta do projeto no DerivedData quase não muda de data quando você compila;
    /// por isso olhamos também filhos e netos (ex.: Logs/Build recebe um arquivo por build).
    static func lastActivity(_ url: URL, skippingChildren skip: Set<String> = []) -> Date {
        let fm = FileManager.default
        func mdate(_ u: URL) -> Date {
            (try? u.resourceValues(forKeys: [.contentModificationDateKey]))?
                .contentModificationDate ?? .distantPast
        }
        var latest = mdate(url)
        guard let kids = try? fm.contentsOfDirectory(at: url, includingPropertiesForKeys: nil) else {
            return latest
        }
        for k in kids {
            latest = max(latest, mdate(k))
            // Não desce em pastas de artefato: elas são enormes e a data delas
            // diz quando houve build, não quando o projeto foi editado.
            if skip.contains(k.lastPathComponent) { continue }
            if let grand = try? fm.contentsOfDirectory(at: k, includingPropertiesForKeys: nil) {
                for g in grand { latest = max(latest, mdate(g)) }
            }
        }
        return latest
    }

    static func children(of root: Root) -> [Item] {
        guard let urls = try? FileManager.default.contentsOfDirectory(
            at: root.url, includingPropertiesForKeys: nil) else { return [] }
        return urls
            .filter { root.filter.matches($0.lastPathComponent) }
            .map { Item(url: $0, size: directorySize($0), lastActivity: lastActivity($0)) }
    }

    /// Itens de uma categoria: descobertos na hora (custom) ou filhos das pastas-raiz.
    static func items(for target: Target) -> [Item] {
        if let kind = target.custom { return CustomItems.items(kind) }
        var out: [Item] = []
        for root in target.roots { out += children(of: root) }
        return out
    }

    /// Mede tudo em paralelo.
    static func scanAll(targets: [Target], infos: [InfoFolder])
        async -> (items: [String: [Item]], infoSizes: [String: Int64]) {
        await withTaskGroup(of: (String, [Item]?, Int64?).self) { group in
            for t in targets where t.command == nil {
                group.addTask { (t.id, DiskOps.items(for: t), nil) }
            }
            for i in infos {
                group.addTask { (i.id, nil, directorySize(i.url)) }
            }
            var items: [String: [Item]] = [:]
            var sizes: [String: Int64] = [:]
            for await (id, list, size) in group {
                if let list { items[id] = list }
                if let size { sizes[id] = size }
            }
            return (items, sizes)
        }
    }

    /// Remove os itens e roda os comandos. Só apaga dentro do HOME.
    static func remove(items: [Item], commands: [[String]],
                       allowedPrefixes: [String]) -> (freed: Int64, failed: Int) {
        let fm = FileManager.default
        let prefixes = allowedPrefixes.map { $0.hasSuffix("/") ? $0 : $0 + "/" }
        var freed: Int64 = 0
        var failed = 0
        for item in items {
            // Só apaga dentro das pastas autorizadas (HOME e as raízes de projeto).
            guard prefixes.contains(where: { item.url.path.hasPrefix($0) }) else {
                failed += 1; continue
            }
            if let cmd = item.command {
                if run(cmd) { freed += item.size } else { failed += 1 }
                continue
            }
            do { try fm.removeItem(at: item.url); freed += item.size } catch { failed += 1 }
        }
        for cmd in commands where !run(cmd) { failed += 1 }
        return (freed, failed)
    }

    private static func run(_ args: [String]) -> Bool {
        guard let exe = args.first else { return false }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: exe)
        p.arguments = Array(args.dropFirst())
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        do { try p.run(); p.waitUntilExit(); return p.terminationStatus == 0 } catch { return false }
    }
}
