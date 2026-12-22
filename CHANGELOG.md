# Changelog

All notable changes to this project are documented here.
The format follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/) and the project uses
[Semantic Versioning](https://semver.org/).

## [Unreleased]

## [1.6.0]

### Changed
- **One set of rules.** The app and the command line now share `DevCleanCore`. The bash cleaner was replaced by a
  Swift CLI with the same flags; `scripts/devclean.sh` still works and existing daily jobs keep running.
- Lighter scans: projects are walked once instead of three times, reopening the menu within 10 minutes reuses the
  last measurement, and the info-only folders are measured only when that section is open.
- The result shows what was removed **and** how much free space the disk really gained.
- Universal download (Apple silicon and Intel). The CLI ships inside the app and as a separate zip.
- Categories for tools that are not on your Mac are hidden.
- CLI: Homebrew cleaning now only deletes old downloads. It no longer runs `brew cleanup`, which also removed old
  installed versions.
- App: logs are judged file by file, as the CLI already did.

### Fixed
- Age and safety are checked again right before deleting, so something you went back to using is kept.
- A cache folder that is a symbolic link to outside your home folder is left alone.
- The contents of a worktree about to be removed are no longer counted twice.
- Hard links are counted once.

### Added
- Unit tests for the rules, run on Linux and macOS.

## [1.5.1]

Safety fixes. If you use 1.5.0, please update.

### Fixed
- `--repo DIR --apply` also ran the whole cache cleaning. It now touches only that project's branches.
- `--gc` could collect the commit of a branch that had just been deleted, so the printed hash was useless.
  The commit is now kept under `refs/devclean/backup` for 30 days.
- The app promised a hash and never showed it. It now lists the removed branches and copies the restore commands.
- A worktree with a git-ignored file that exists only there (such as `.env`) was removed. It is now kept.
- A worktree whose state git could not read was treated as clean by the CLI. It is now kept.
- `--repo .` silently did nothing. Relative paths work, and an invalid project exits with an error.
- The app cleaned VS Code, Cursor, Slack and Chrome caches while they were open. Each is now its own row and
  waits for its app to be closed.

### Changed
- The app is compiled, and the tests run with the system bash, on macOS in every pull request that changes them.

## [1.5.0]

### Added
- **Local branches** cleanup, per project. App: a *Local branches* list under Projects with a checkbox per
  repository. CLI: `--branches`, `--repo DIR`, `--branch-days N`, `--branch-gone`, `--gc`.
  Only local branches already merged into the base branch, idle 14+ days, never the current one, ones
  checked out in a worktree, or protected names. Remote branches are never touched. Optional
  `--branch-gone` for squash-merged PRs and optional plain `git gc`.

## [1.4.0] - first public release

### App (menu bar, SwiftUI)
- Free space in the menu bar; one-click cleaning with a size per category and a confirmation step.
- Categories: Xcode DerivedData and caches, SwiftPM / CocoaPods, Gradle (build cache, old versions,
  dependencies opt-in), npm, Homebrew, pip / uv / Bun / Yarn / Cargo, logs, VS Code / Cursor / Slack /
  Chrome caches, Claude app caches.
- New: Sparkle update packages, old Claude Code versions (keeps the 2 newest), idle simulators
  (opt-in, via `simctl delete`), old Claude app versions (opt-in).
- **Projects**: configurable root folders; finds `node_modules`, `Pods`, `build`, `target`, ... next to a
  marker file, only for projects idle longer than the age filter.
- **Git worktrees** left behind by agent runs, removed only when clean, fully pushed and idle.
- **Disk growth**: hourly history, free-space chart, folders that grew in the last 24 h, and a warning
  when 10 GB or more disappears within an hour.
- **Memory**: swap in use, top consumers grouped by name, and non-destructive actions (stop Gradle
  daemons, shut down simulators, close the Android emulator, stop Colima, unload Ollama models).
- Info-only list for data DevClean never deletes (archives, AVDs, VM disks, models, backups).
- Launch at login, app icon.

### CLI
- `scripts/devclean.sh`: dry run by default, `--apply` to delete; `--if-low`, `--days`, `--gradle-deps`,
  `--docker`, `--sim-days`, `--keep-versions`, `--root`, `--no-worktrees`; daily launchd agent with
  `--install-agent`.
- `scripts/devclean-watch.sh`: `now`, `snapshot`, `history`, `diff`, `install`, `uninstall`.
- `scripts/devclean-audit.sh`: read-only audit of space not covered yet.

### Project
- MIT license, CI (ShellCheck, smoke tests, macOS build), release workflow on `v*` tags.

[Unreleased]: https://github.com/Viniciuscarvalho/devclean/compare/v1.6.0...HEAD
[1.6.0]: https://github.com/Viniciuscarvalho/devclean/compare/v1.5.1...v1.6.0
[1.5.1]: https://github.com/Viniciuscarvalho/devclean/compare/v1.5.0...v1.5.1
[1.5.0]: https://github.com/Viniciuscarvalho/devclean/compare/v1.4.0...v1.5.0
[1.4.0]: https://github.com/Viniciuscarvalho/devclean/releases/tag/v1.4.0
