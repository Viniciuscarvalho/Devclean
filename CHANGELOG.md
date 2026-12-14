# Changelog

All notable changes to this project are documented here.
The format follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/) and the project uses
[Semantic Versioning](https://semver.org/).

## [Unreleased]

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

[Unreleased]: https://github.com/Viniciuscarvalho/devclean/compare/v1.4.0...HEAD
[1.4.0]: https://github.com/Viniciuscarvalho/devclean/releases/tag/v1.4.0
