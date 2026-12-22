import DevCleanCore
import Foundation

/// Tarefa diária do launchd.
struct Agent {
    let home: String
    private let label = "dev.vinicius.devclean"
    private var plist: String { "\(home)/Library/LaunchAgents/\(label).plist" }
    private var log: String { "\(home)/Library/Logs/devclean.log" }
    private var domain: String { "gui/\(getuid())" }

    func install(executable: String, ifLow: Int) -> Int32 {
        let job: [String: Any] = [
            "Label": label,
            "ProgramArguments": [executable, "--apply", "--if-low", String(ifLow)],
            "EnvironmentVariables": ["PATH": ProcessRunner.toolPath],
            "StartCalendarInterval": ["Hour": 10, "Minute": 17],
            "StandardOutPath": log,
            "StandardErrorPath": log,
        ]
        do {
            for file in [plist, log] {
                try FileManager.default.createDirectory(
                    atPath: (file as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
            }
            let data = try PropertyListSerialization.data(fromPropertyList: job, format: .xml, options: 0)
            try data.write(to: URL(fileURLWithPath: plist), options: .atomic)
        } catch {
            warn("Não consegui gravar o agendamento: \(error.localizedDescription)")
            return 1
        }
        _ = ProcessRunner.status(["/bin/launchctl", "bootout", domain, plist])
        guard ProcessRunner.status(["/bin/launchctl", "bootstrap", domain, plist]) == 0 else {
            warn("O launchctl recusou o agendamento.")
            return 1
        }
        print("Agente instalado: roda todo dia às 10:17 se houver menos de \(ifLow) GB livres. Log: \(log)")
        print("Ele executa: \(executable)")
        return 0
    }

    func uninstall() -> Int32 {
        _ = ProcessRunner.status(["/bin/launchctl", "bootout", domain, plist])
        try? FileManager.default.removeItem(atPath: plist)
        print("Agente removido.")
        return 0
    }
}
