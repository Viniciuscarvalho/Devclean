import Foundation
#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#endif

/// Leitura de disco direto no POSIX: bem mais leve que FileManager + resourceValues por arquivo.
/// Nunca segue links simbólicos.
public enum FileTools {
    public enum Kind: Sendable { case directory, file, link, other }

    struct Info {
        let kind: Kind
        let modified: Date
    }

    static func info(_ path: String) -> Info? {
        var st = stat()
        guard lstat(path, &st) == 0 else { return nil }
        #if canImport(Darwin)
        let seconds = Double(st.st_mtimespec.tv_sec) + Double(st.st_mtimespec.tv_nsec) / 1e9
        #else
        let seconds = Double(st.st_mtim.tv_sec) + Double(st.st_mtim.tv_nsec) / 1e9
        #endif
        return Info(kind: kind(st), modified: Date(timeIntervalSince1970: seconds))
    }

    private static func kind(_ st: stat) -> Kind {
        switch st.st_mode & S_IFMT {
        case S_IFDIR: return .directory
        case S_IFREG: return .file
        case S_IFLNK: return .link
        default: return .other
        }
    }

    public static func isDirectory(_ path: String) -> Bool { info(path)?.kind == .directory }

    /// Percorre os filhos diretos. Abre um descritor por vez, mesmo em árvores fundas.
    private static func forEachEntry(_ path: String, _ body: (String, stat) -> Void) {
        guard let dir = opendir(path) else { return }
        defer { closedir(dir) }
        let fd = dirfd(dir)
        while let entry = readdir(dir) {
            withUnsafePointer(to: &entry.pointee.d_name) { tuple in
                tuple.withMemoryRebound(to: CChar.self, capacity: 1) { name in
                    // "." e ".."
                    if name[0] == 46 && (name[1] == 0 || (name[1] == 46 && name[2] == 0)) { return }
                    var st = stat()
                    guard fstatat(fd, name, &st, AT_SYMLINK_NOFOLLOW) == 0 else { return }
                    body(String(cString: name), st)
                }
            }
        }
    }

    public static func entries(_ path: String) -> [(name: String, kind: Kind)] {
        var out: [(name: String, kind: Kind)] = []
        forEachEntry(path) { name, st in out.append((name, kind(st))) }
        return out
    }

    /// Espaço ocupado em disco. Um arquivo com vários hard links conta uma vez só.
    public static func size(_ path: String) -> Int64 {
        var root = stat()
        guard lstat(path, &root) == 0 else { return 0 }
        if kind(root) != .directory { return Int64(root.st_blocks) * 512 }
        var total: Int64 = 0
        var linked = Set<UInt64>()
        var pending = [path]
        while let dir = pending.popLast() {
            forEachEntry(dir) { name, st in
                if kind(st) == .directory {
                    // Não atravessa para outro volume montado aqui dentro.
                    if st.st_dev == root.st_dev { pending.append(dir + "/" + name) }
                    return
                }
                if st.st_nlink > 1 && !linked.insert(UInt64(st.st_ino)).inserted { return }
                total += Int64(st.st_blocks) * 512
            }
        }
        return total
    }

    /// Arquivos comuns em qualquer profundidade.
    static func files(under path: String) -> [String] {
        var out: [String] = []
        var pending = [path]
        while let dir = pending.popLast() {
            forEachEntry(dir) { name, st in
                switch kind(st) {
                case .directory: pending.append(dir + "/" + name)
                case .file: out.append(dir + "/" + name)
                default: break
                }
            }
        }
        return out
    }

    /// Espaço livre real do volume (sem contar o que o macOS chama de "removível").
    public static func freeBytes(at path: String) -> Int64 {
        var fs = statvfs()
        guard statvfs(path, &fs) == 0 else { return 0 }
        return Int64(fs.f_bavail) * Int64(fs.f_frsize)
    }

    public static func realPath(_ path: String) -> String? {
        guard let raw = realpath(path, nil) else { return nil }
        defer { free(raw) }
        return String(cString: raw)
    }
}

/// Como medir a última atividade de algo. Fica guardado no item para ser conferido de novo
/// na hora de apagar: a varredura pode ter alguns minutos.
public struct ActivityProbe: Hashable, Sendable {
    let path: String
    /// Quantos níveis abaixo olhar. A pasta de um projeto no DerivedData quase não muda de data
    /// quando você compila; quem muda são os netos (ex.: Logs/Build).
    var depth = 2
    /// Pastas em que não se entra: artefatos enormes, cuja data diz quando houve build,
    /// não quando o projeto foi editado.
    var skipping: Set<String> = []

    func latest() -> Date {
        guard let top = FileTools.info(path) else { return .distantPast }
        var latest = top.modified
        var level = top.kind == .directory ? [path] : []
        for _ in 0..<depth {
            var next: [String] = []
            for dir in level {
                for entry in FileTools.entries(dir) {
                    let full = dir + "/" + entry.name
                    if let date = FileTools.info(full)?.modified, date > latest { latest = date }
                    if entry.kind == .directory && !skipping.contains(entry.name) { next.append(full) }
                }
            }
            level = next
        }
        return latest
    }
}

/// Onde é permitido apagar. Compara caminhos reais: um link simbólico no meio do caminho
/// não consegue levar a remoção para fora.
public struct SafeArea: Sendable {
    private let roots: [String]

    public init(_ paths: [String]) {
        roots = paths.compactMap { FileTools.realPath($0) }.filter { $0 != "/" }
    }

    /// Dentro de uma das áreas, e nunca a própria raiz dela.
    public func contains(_ path: String) -> Bool {
        let url = URL(fileURLWithPath: path)
        let name = url.lastPathComponent
        guard !name.isEmpty, name != "/", name != ".", name != "..",
              let parent = FileTools.realPath(url.deletingLastPathComponent().path) else { return false }
        let real = (parent == "/" ? "" : parent) + "/" + name
        if roots.contains(real) { return false }
        return roots.contains { real.hasPrefix($0 + "/") }
    }

    /// Uma pasta cujo conteúdo pode ser limpo (a própria área ou algo dentro dela).
    public func allowsContents(of path: String) -> Bool {
        guard let real = FileTools.realPath(path) else { return false }
        return roots.contains { real == $0 || real.hasPrefix($0 + "/") }
    }
}
