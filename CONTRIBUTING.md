# Contributing to DevClean

Thanks for helping. DevClean deletes files on people's machines, so the bar for changes is
"boring and safe" before "clever".

## Layout

| Path | What it is |
|---|---|
| `Sources/DevCleanCore/` | **All the rules.** No UI, no dependencies; builds and is tested on Linux too |
| `Sources/DevClean/` | The menu bar app (SwiftUI, macOS 13+), only the screen |
| `Sources/devclean-cli/` | The command line (dry run by default) |
| `scripts/devclean.sh` | Finds the CLI and passes the flags on |
| `scripts/devclean-watch.sh` | Finds what is filling the disk and records history |
| `scripts/devclean-audit.sh` | Read-only audit of space DevClean does not cover yet |
| `scripts/build-app.sh` | Builds `build/DevClean.app` (ad-hoc signed) |
| `scripts/update.sh` | Builds and replaces `/Applications/DevClean.app` |
| `tests/DevCleanCoreTests/` | Unit tests for the rules |
| `tests/smoke.sh` | Runs the CLI against a throwaway fake `$HOME` |

## Setup

```bash
git clone https://github.com/Viniciuscarvalho/devclean.git
cd devclean
swift test                # rules, safe to run anywhere (temp folders)
swift build && DEVCLEAN_BIN=.build/debug/devclean-cli tests/smoke.sh   # CLI on a temp HOME
scripts/build-app.sh      # needs macOS 13+ and Xcode / Swift 5.9+
```

Linting: `shellcheck -s bash --severity=warning scripts/*.sh tests/*.sh`

## Adding something to clean

1. `Sources/DevCleanCore/Catalog.swift` — add a `Target`. The app and the CLI both read this list.
   If the items need special discovery, add a case to `Discovery` and handle it in `Discovery.swift`.
2. `tests/DevCleanCoreTests/` — test what is removed **and what is kept**.
3. `CHANGELOG.md`.

Decide the category honestly:

| Category | Rule |
|---|---|
| Clean automatically | Recreated on demand, and removing it costs the user nothing but time |
| Opt-in (unchecked) | Recreatable, but expensive (large downloads, long rebuilds) or hard to judge |
| Info only | Anything that can hold user data: VMs, emulators, models, archives, backups |

## Safety rules

These are invariants. A change that weakens one will not be merged.

1. **Delete only inside `$HOME`** (or a project root the user chose). Never `$HOME` itself.
2. **Prove a project before touching its artifacts.** `node_modules`, `Pods`, `build` and similar are
   removed only next to a marker file (`package.json`, `Podfile`, `settings.gradle`, `Cargo.toml`, ...).
3. **Respect "in use".** Skip items with recent activity; skip DerivedData while Xcode is open.
4. **Git worktrees** are removed only if: not locked, no uncommitted or untracked-and-not-ignored
   files, no commits that exist only locally, no git-ignored file that exists only there (`.env`, keys;
   regenerable folders such as `node_modules` do not count), and no recent activity. Use `git worktree remove`
   **without** `--force`. Never touch the main worktree. Branches stay.
   **Local branches** (opt-in) are deleted only if: not current, not in any worktree, not protected,
   already inside the base branch (or, opt-in, upstream gone), and idle 14+ days. Local only: no
   `push --delete`, no `fetch`. The commit is saved under
   `refs/devclean/backup` for 30 days before the branch is deleted, and the hash is always shown.
5. **Never delete user data stores** — Docker/Colima volumes, simulators' data (except through
   `simctl`), AVDs, Ollama models, Time Machine data. Show the size, link the official way to shrink it.
6. **Dry run first.** The CLI changes nothing without `--apply`; the app asks before deleting.
7. **No telemetry, no network** except tools the user already has (`git`, `xcrun`, `docker`).

## CI cost

Standard runners are free for public repositories, but keep runs short and scoped anyway:

- `ci.yml` (Linux): ShellCheck, `swift test` and `tests/smoke.sh` against the CLI. Runs on every PR.
- `macos.yml` (macOS): builds the universal app and repeats the tests with the system tools. Runs on PRs and
  pushes to `main` that change the app, the scripts or the tests. 12-minute timeout, superseded runs are
  cancelled. If the repository ever becomes private, drop its `pull_request` trigger.
- `release.yml`: only on `v*` tags.

The repository uses SHA-256 git objects, which `actions/checkout` does not support yet, so the workflows
check out with plain `git` commands. Keep that when adding workflows.

## Pull requests

- Keep them small and focused.
- Say what you tested, on which macOS version.
- Shell scripts must stay compatible with macOS' bash 3.2 (no `mapfile`, no associative arrays).
- Swift: no third-party dependencies; keep expressions simple (long chained `map`/`+` expressions can
  time out the type checker).

## Reporting a bad deletion

If DevClean removed something it should not have, open an issue titled accordingly and include the
dry-run output. These get priority over everything else.
