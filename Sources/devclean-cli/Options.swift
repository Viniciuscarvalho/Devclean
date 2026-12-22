import Foundation

struct UsageError: Error { let message: String }

struct Options {
    enum Mode { case clean, installAgent, uninstallAgent, help }
    var mode = Mode.clean
    var apply = false
    var days = 7
    var gradleDays = 30
    var gradleDeps = false
    var ifLow = 0
    var docker = false
    var simulatorDays = 0
    var keepVersions = 2
    var worktreeDays = 7
    var worktrees = true
    var roots: [String] = []
    var branches = false
    var repos: [String] = []
    var branchDays = 14
    var branchGone = false
    var gc = false
    var force = false
    var agentIfLow = 100

    static let help = """
    devclean — limpeza segura de DerivedData e caches de desenvolvimento no macOS.

    Por padrão faz DRY-RUN (só mostra o que removeria). Use --apply para apagar.

      --apply              remove de fato
      --days N             idade para DerivedData, Xcode, SwiftPM, CocoaPods e editores (padrão 7; 0 = qualquer)
      --gradle-days N      idade para versões antigas, JDKs e daemon do Gradle (padrão 30)
      --gradle-deps        inclui ~/.gradle/caches/modules-2 (rebaixa tudo depois)
      --if-low N           só roda se houver menos de N GB livres
      --docker             inclui prune de imagens e cache de build antigos (nunca volumes)
      --sim-days N         remove simuladores desligados e sem uso há N dias (padrão: desligado)
      --keep-versions N    versões do Claude Code que ficam (padrão 2)
      --root PASTA         onde procurar repositórios git (repetível; padrão ~/Developer)
      --worktree-days N    worktrees git só saem se paradas há N dias (padrão 7)
      --no-worktrees       não mexe em worktrees
      --branches           limpeza normal + branches LOCAIS já mescladas (nunca mexe no remoto)
      --repo PASTA         SÓ as branches deste projeto; não toca em mais nada (repetível)
      --branch-days N      só branches paradas há N dias (padrão 14)
      --branch-gone        inclui branches cujo remoto foi apagado (PR com squash)
      --gc                 roda git gc depois (com --repo ou --branches)
      --force              limpa caches de apps que estão abertos
      --install-agent      agenda execução DIÁRIA via launchd (10:17)
      --agent-if-low N     com --install-agent: só limpa se houver menos de N GB livres (padrão 100)
      --uninstall-agent    remove o agendamento
    """

    init(_ arguments: [String]) throws {
        var rest = arguments[...]
        func value(_ flag: String) throws -> String {
            guard let next = rest.popFirst(), !next.isEmpty else { throw UsageError(message: "\(flag): faltou o valor") }
            return next
        }
        func number(_ flag: String, min: Int = 0) throws -> Int {
            let text = try value(flag)
            guard let n = Int(text), n >= min, n <= 100_000 else {
                throw UsageError(message: "\(flag): valor inválido: \(text)")
            }
            return n
        }
        while let flag = rest.popFirst() {
            switch flag {
            case "--apply": apply = true
            case "--days": days = try number(flag)
            case "--gradle-days": gradleDays = try number(flag)
            case "--gradle-deps": gradleDeps = true
            case "--if-low": ifLow = try number(flag)
            case "--docker": docker = true
            case "--sim-days": simulatorDays = try number(flag)
            case "--keep-versions": keepVersions = try number(flag, min: 1)
            case "--worktree-days": worktreeDays = try number(flag)
            case "--no-worktrees": worktrees = false
            case "--root": roots.append(try value(flag))
            case "--branches": branches = true
            case "--repo": repos.append(try value(flag))
            case "--branch-days": branchDays = try number(flag)
            case "--branch-gone": branchGone = true
            case "--gc": gc = true
            case "--force": force = true
            case "--install-agent": mode = .installAgent
            case "--agent-if-low": agentIfLow = try number(flag, min: 1)
            case "--uninstall-agent": mode = .uninstallAgent
            case "-h", "--help": mode = .help
            default: throw UsageError(message: "Opção desconhecida: \(flag)")
            }
        }
        if (gc || branchGone) && !branches && repos.isEmpty {
            throw UsageError(message: "--gc e --branch-gone precisam de --repo PASTA ou --branches")
        }
    }
}
