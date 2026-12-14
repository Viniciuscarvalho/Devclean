import Foundation

/// Executa programas externos de forma síncrona. Chamado sempre fora da main thread.
enum ProcessRunner {
    /// PATH para ferramentas instaladas pelo Homebrew (o app não herda o PATH do terminal).
    static let toolPath = "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin"

    /// Roda o programa e devolve a saída padrão. Nil se não conseguiu iniciar ou saiu com erro.
    static func output(_ args: [String], path: String? = nil) -> Data? {
        guard let exe = args.first else { return nil }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: exe)
        p.arguments = Array(args.dropFirst())
        if let path = path {
            var env = ProcessInfo.processInfo.environment
            env["PATH"] = path
            p.environment = env
        }
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = FileHandle.nullDevice
        do { try p.run() } catch { return nil }
        // Lê tudo ANTES de esperar: com saída grande, esperar primeiro trava o processo.
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return p.terminationStatus == 0 ? data : nil
    }

    static func text(_ args: [String], path: String? = nil) -> String? {
        guard let data = output(args, path: path) else { return nil }
        return String(data: data, encoding: .utf8)
    }

    /// Código de saída (-1 se não iniciou).
    static func status(_ args: [String], path: String? = nil) -> Int32 {
        guard let exe = args.first else { return -1 }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: exe)
        p.arguments = Array(args.dropFirst())
        if let path = path {
            var env = ProcessInfo.processInfo.environment
            env["PATH"] = path
            p.environment = env
        }
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        do { try p.run() } catch { return -1 }
        p.waitUntilExit()
        return p.terminationStatus
    }
}
