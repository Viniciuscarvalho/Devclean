import Foundation

/// Executa programas externos de forma síncrona. Chamado sempre fora da main thread.
public enum ProcessRunner {
    /// PATH para ferramentas instaladas pelo Homebrew (o app não herda o PATH do terminal).
    public static let toolPath = "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin"

    private static func process(_ args: [String], _ extra: [String: String]) -> Process? {
        guard let exe = args.first else { return nil }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: exe)
        p.arguments = Array(args.dropFirst())
        p.environment = ProcessInfo.processInfo.environment.merging(extra) { _, new in new }
        p.standardError = FileHandle.nullDevice
        return p
    }

    /// Saída padrão, ou nil se não iniciou ou saiu com erro.
    public static func output(_ args: [String], environment: [String: String] = [:]) -> Data? {
        guard let p = process(args, environment) else { return nil }
        let pipe = Pipe()
        p.standardOutput = pipe
        do { try p.run() } catch { return nil }
        // Lê tudo ANTES de esperar: com saída grande, esperar primeiro trava o processo.
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return p.terminationStatus == 0 ? data : nil
    }

    public static func text(_ args: [String], environment: [String: String] = [:]) -> String? {
        output(args, environment: environment).map { String(decoding: $0, as: UTF8.self) }
    }

    /// Código de saída (-1 se não iniciou).
    public static func status(_ args: [String], environment: [String: String] = [:]) -> Int32 {
        guard let p = process(args, environment) else { return -1 }
        p.standardOutput = FileHandle.nullDevice
        do { try p.run() } catch { return -1 }
        p.waitUntilExit()
        return p.terminationStatus
    }
}
