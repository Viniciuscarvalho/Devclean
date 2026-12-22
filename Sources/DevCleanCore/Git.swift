import Foundation

enum Git {
    /// Roda o git numa pasta. `ok` é falso se ele não iniciou ou saiu com erro:
    /// quem chama precisa olhar, porque saída vazia sozinha não quer dizer "limpo".
    @discardableResult
    static func run(_ args: [String], in dir: String) -> (ok: Bool, out: String) {
        // GIT_OPTIONAL_LOCKS=0: status não pode tomar o lock do índice de um agente em execução.
        let env = ["GIT_OPTIONAL_LOCKS": "0", "GIT_TERMINAL_PROMPT": "0"]
        guard let data = ProcessRunner.output(["/usr/bin/git", "-C", dir] + args, environment: env) else {
            return (false, "")
        }
        let text = String(decoding: data, as: UTF8.self)
        return (true, text.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    static func lines(_ text: String) -> [String] {
        text.split(separator: "\n").map(String.init)
    }

    struct Worktree {
        var path = ""
        var branch = ""
        var locked = false
    }

    /// Todas as worktrees; a primeira é sempre a principal. Nil se o git falhou.
    static func worktrees(of repo: String) -> [Worktree]? {
        let listing = run(["worktree", "list", "--porcelain"], in: repo)
        guard listing.ok else { return nil }
        var out: [Worktree] = []
        for line in lines(listing.out) {
            if line.hasPrefix("worktree ") {
                out.append(Worktree(path: String(line.dropFirst("worktree ".count))))
            } else if out.isEmpty {
                continue
            } else if line.hasPrefix("branch refs/heads/") {
                out[out.count - 1].branch = String(line.dropFirst("branch refs/heads/".count))
            } else if line == "detached" {
                out[out.count - 1].branch = "(detached)"
            } else if line.hasPrefix("locked") {
                out[out.count - 1].locked = true
            }
        }
        return out
    }
}
