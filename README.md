<div align="center">

<img src="Resources/AppIcon.svg" width="120" alt="DevClean icon">

# DevClean

**A menu bar app (and CLI) that gives disk space back to developers on macOS.**
DerivedData, Gradle, simulators, `node_modules`, agent worktrees and more: measured, explained, and
removed only when it is safe.

[![CI](https://github.com/Viniciuscarvalho/devclean/actions/workflows/ci.yml/badge.svg)](https://github.com/Viniciuscarvalho/devclean/actions/workflows/ci.yml)
[![License: MIT](https://img.shields.io/badge/license-MIT-blue.svg)](LICENSE)
![macOS 13+](https://img.shields.io/badge/macOS-13%2B-black)
![Swift 5.9](https://img.shields.io/badge/Swift-5.9-orange)
[![Release](https://img.shields.io/github/v/release/Viniciuscarvalho/devclean?display_name=tag)](https://github.com/Viniciuscarvalho/devclean/releases)

English · [Português (BR)](README.pt-BR.md)

</div>

> **Note**
> The app's interface and the scripts' messages are currently in Brazilian Portuguese. An English
> localization is on the [roadmap](#roadmap) and a great first contribution.

---

## Why

A developer's Mac fills up quietly: Xcode builds, simulators, Gradle, package caches, Docker VMs,
AI-agent worktrees. Tools that "clean everything" are scary, and doing it by hand is tedious.
DevClean is built around three rules:

1. **Show before delete.** Every category has a size, an explanation and a checkbox.
2. **Only what is recreatable.** Anything that can hold your data (VMs, emulators, models, archives) is
   shown as information and never deleted.
3. **Prove it is unused.** Recent activity, running apps, unpushed commits and uncommitted changes all
   keep an item safe.

## Pick your path

<details open>
<summary><b>🅰️ I just want the app</b> (recommended)</summary>

1. Download **`DevClean-<version>.zip`** from the [latest release](https://github.com/Viniciuscarvalho/devclean/releases/latest).
2. Unzip it and drag **DevClean.app** to **/Applications**.
3. The app is not notarized yet, so macOS will block the first launch. Remove the quarantine flag once:

   ```bash
   xattr -dr com.apple.quarantine /Applications/DevClean.app
   open /Applications/DevClean.app
   ```

   Or: try to open it, then **System Settings → Privacy & Security → Open Anyway**.
4. A drive icon with your free space appears in the menu bar. Click it.

Optional: tick **Abrir no login** (open at login). It only works from `/Applications`.

Verify the download (optional): `shasum -a 256 -c DevClean-<version>.zip.sha256`

</details>

<details>
<summary><b>🅱️ I want to build it from source</b></summary>

Requires macOS 13+ and Xcode (or the Swift 5.9+ toolchain).

```bash
git clone https://github.com/Viniciuscarvalho/devclean.git
cd devclean
scripts/update.sh
```

`scripts/update.sh` builds the app, replaces `/Applications/DevClean.app` and opens it. To only build:

```bash
scripts/build-app.sh          # produces build/DevClean.app (ad-hoc signed)
```

Updating later is the same: `git pull && scripts/update.sh`.

</details>

<details>
<summary><b>🅲 I only want the command line</b> (no app)</summary>

```bash
unzip devclean-cli-<version>.zip          # from the latest release
sudo mv devclean /usr/local/bin/

devclean                 # DRY RUN: shows what would be removed, deletes nothing
devclean --apply         # actually removes it
```

If macOS blocks it: `xattr -d com.apple.quarantine /usr/local/bin/devclean`. Already have the app? The same tool
is inside it: `/Applications/DevClean.app/Contents/Helpers/devclean`. In a clone, `scripts/devclean.sh` runs it.

Keep it clean automatically (daily at 10:17, only when free space is below 100 GB):

```bash
devclean --install-agent
devclean --install-agent --agent-if-low 60    # different threshold
devclean --uninstall-agent
```

</details>

> **Tip: always do a dry run first.** `scripts/devclean.sh` with no flags changes nothing.

## What it cleans

| Category | Default | Notes |
|---|:---:|---|
| Xcode DerivedData | ✅ | Skipped while Xcode is open; projects with recent builds are kept |
| Xcode documentation cache, CoreSimulator caches | ✅ | |
| Unavailable simulators | ✅ | `xcrun simctl delete unavailable` |
| **Idle simulators** (30 days, shut down) | ⬜ | Opt-in, removed through `simctl delete` |
| SwiftPM, CocoaPods | ✅ | |
| Gradle build cache, transforms, jars | ✅ | |
| Gradle old versions, wrappers, JDKs, daemon | ✅ | Only items idle for 30+ days |
| Gradle dependencies (`modules-2`) | ⬜ | Opt-in: everything is downloaded again |
| npm, Homebrew | ✅ | |
| pip, uv, Bun, Yarn, Cargo | ✅ | 30+ days idle |
| Logs and crash reports | ✅ | 30+ days old |
| VS Code, Cursor, Slack, Chrome caches | ✅ | Close the app first |
| Claude app caches | ✅ | Never touches sessions or settings |
| **Sparkle update packages** | ✅ | WhatsApp, Slack and others; idle 1+ day |
| **Old Claude Code versions** | ✅ | Keeps the 2 newest |
| **Projects**: `node_modules`, `Pods`, `build`, `target`, `.next`, … | ✅ | Only next to a marker file, only idle projects |
| **Git worktrees** from agent runs | ✅ | Only clean, fully pushed and idle ([rules](#safety-model)) |
| **Local git branches** already merged | ✅ | Per project; local only, idle 14+ days, never the current one ([details](#local-branches)) |

**Shown but never deleted:** Xcode Archives, DeviceSupport, simulator data and runtimes, Android SDK and
AVDs, Colima and Docker Desktop disks, Ollama and Hugging Face models, Maven, nvm, rustup, iOS backups,
the Trash, and the Claude desktop VM. Each one links to the official way to shrink it.

## A tour of the app

<details>
<summary><b>Categories and the age filter</b></summary>

Each row shows what would be freed with the current filter (**any age / 7 days / 30 days**). Untick what
you want to keep, then press **Limpar** and confirm. Rows blocked by a running app (for example Xcode)
tell you to close it first.

</details>

<details>
<summary><b>Projects: find <code>node_modules</code>, <code>Pods</code>, <code>build</code>…</b></summary>

Add the folders where your projects live (for example `~/Developer`) and press **Varrer**. DevClean walks
them up to 6 levels deep and lists artifact types with sizes. An artifact is only offered when:

- a marker file proves it belongs to a real project (`package.json` → `node_modules`, `Podfile` → `Pods`,
  `settings.gradle` → `build`, `Cargo.toml` → `target`, `.xcodeproj` → `DerivedData`, …), and
- the project itself has been idle longer than the age filter (artifact folders are ignored when
  measuring activity).

`.venv` and `dist` are unticked by default.

</details>

<details>
<summary><b>Git worktrees left by AI agents</b></summary>

Agent tools often leave a worktree per run. DevClean finds them with `git worktree list` and removes one
only if **all** of this holds: it is not locked, has no uncommitted or untracked (non-ignored) files, has
no commits that exist only locally, has no git-ignored file that exists only there (a `.env`, a key; an
identical copy of the main project's file or `node_modules` does not count), and nothing in it changed
recently. It uses `git worktree remove`
without `--force`, never touches the main worktree, and your branches stay.

</details>

<details id="local-branches">
<summary><b>Local branches that are already merged</b></summary>

A branch itself costs a few bytes; the real weight is the objects it keeps alive plus loose objects that
`git gc` can compact. So this is mostly hygiene, with an optional `--gc` to reclaim space.

Pick a project (app: check it in the *Local branches* list; CLI: `--repo PATH`). A branch is deleted only if
**all** of this holds: it is not the current branch and not checked out in any worktree, it is not
protected (`main`, `master`, `develop`, `release/*`, `hotfix/*`, …), its commit is already inside
`origin/main` (so no commit is lost), and it has not changed in the last 14 days. Remote branches are never
touched, there is no `fetch` or `push`. Each deletion prints the hash so you can bring it back with
`git branch <name> <hash>`.

Squash-merged PRs are not "merged" for git. Opt in with `--branch-gone` (app: a checkbox) to also remove
branches whose remote was deleted; run `git fetch --prune` in the project first so git knows which ones.
Before deleting, the commit is saved under `refs/devclean/backup` for 30 days, so the hash keeps working
even after `--gc`. The app lists the removed branches with a button that copies the restore commands.

</details>

<details>
<summary><b>Disk growth: when and what filled the disk</b></summary>

Press **Ativar monitoramento** once. DevClean installs a small launchd job that records, every hour and
only on AC power, the size of the folders that usually grow. Then the app shows:

- a chart of free space over time,
- the folders that grew the most in the last 24 hours,
- a warning icon in the menu bar if 10 GB or more disappears within an hour.

It only reads folder sizes and writes its own records to `~/.devclean/history`.

</details>

<details>
<summary><b>Memory and processes</b></summary>

Shows swap in use and the biggest memory consumers, grouped by name (many `claude` processes appear as one
row). When something is running you get a button, always with a confirmation, to stop Gradle daemons, shut
down iOS simulators, close the Android emulator, stop Colima or unload an Ollama model. None of these
delete files.

</details>

## Safety model

```mermaid
flowchart TD
    A[Candidate item] --> B{Inside your HOME<br/>or a project root you chose?}
    B -- no --> X[Refused]
    B -- yes --> C{Can it hold user data?<br/>VMs, emulators, models, archives}
    C -- yes --> I[Info only: size shown, never deleted]
    C -- no --> D{In use?<br/>recent activity or app running}
    D -- yes --> K[Kept]
    D -- no --> E{Project artifact?}
    E -- yes --> F{Marker file proves a project?}
    F -- no --> K
    F -- yes --> G[Offered]
    E -- no --> G
    G --> H[You confirm] --> R[Removed]
```

- Dry run by default in the CLI; confirmation in the app.
- Nothing outside `$HOME` (or the roots you pick) is ever deleted, and never `$HOME` itself.
- No network, no telemetry. Only tools you already have are invoked (`git`, `xcrun`, `docker`).
- The rules are written down in [CONTRIBUTING.md](CONTRIBUTING.md#safety-rules) and live in one place, `Sources/DevCleanCore`,
  used by both the app and the CLI. Unit tests and `tests/smoke.sh` exercise them on a throwaway fake `$HOME`.

## Disk filling up fast? Start here

<details>
<summary><b>"I lost 30 GB overnight"</b></summary>

```bash
scripts/devclean-watch.sh now -t 24 -M     # what was created or touched in the last 24 h
scripts/devclean-watch.sh install          # hourly history, so next time you see exactly when
scripts/devclean-watch.sh history          # timeline of free space (▼ marks big drops)
scripts/devclean-watch.sh diff -t 24       # folders that grew the most
```

Give your terminal **Full Disk Access** (System Settings → Privacy & Security) to see everything.

</details>

<details>
<summary><b>"Swap is huge and the Mac is slow"</b></summary>

Swap shown by macOS can stay high long after the memory peak that caused it; a restart clears it. Then
check the top consumers in the app's **Memória e processos** section. Typical causes: an Android emulator,
iOS simulators, Gradle daemons, a Docker VM (Colima) and local models running together.

</details>

<details>
<summary><b>"Docker or Colima is using 15+ GB"</b></summary>

The VM disk lives in `~/.colima`. With the VM running: `docker system prune -a`. DevClean never deletes it,
but `scripts/devclean.sh --docker --apply` prunes old images and build cache (never volumes).

</details>

<details>
<summary><b>"Xcode and simulators are eating my disk"</b></summary>

DerivedData and unavailable simulators are cleaned automatically. For the rest, list them with
`xcrun simctl list devices`, enable **Simuladores parados há 30 dias** (opt-in) or delete by hand with
`xcrun simctl delete <UDID>`. Old runtimes are removed in Xcode → Settings → Components.

</details>

<details>
<summary><b>"What else is out there that DevClean does not cover?"</b></summary>

```bash
scripts/devclean-audit.sh            # read-only; marks new and partially covered folders
scripts/devclean-audit.sh --big      # also lists files over 1 GB in your home folder
```

</details>

## Command-line reference

<details>
<summary><b><code>scripts/devclean.sh</code> flags</b></summary>

| Flag | Meaning |
|---|---|
| *(none)* | Dry run |
| `--apply` | Delete for real |
| `--days N` | Age for DerivedData, Xcode, SwiftPM, CocoaPods, editors (default 7; `0` = any age) |
| `--gradle-days N` | Age for Gradle versions, wrappers, JDKs, daemon (default 30) |
| `--gradle-deps` | Also remove Gradle `modules-2` |
| `--if-low GB` | Run only if free space is below `GB` |
| `--docker` | Prune old Docker images and build cache (never volumes) |
| `--sim-days N` | Remove shut-down simulators idle for `N` days (off by default) |
| `--keep-versions N` | Claude Code versions to keep (default 2) |
| `--worktree-days N` | Worktrees must be idle for `N` days (default 7) |
| `--root DIR` | Where to look for git repositories (repeatable; default `~/Developer`) |
| `--no-worktrees` | Leave worktrees alone |
| `--branches` | The normal cleaning **plus** merged **local** branches (never the remote) |
| `--repo DIR` | **Only** the branches of this project; no cache is touched (repeatable) |
| `--branch-days N` | Branches must be idle for `N` days (default 14) |
| `--branch-gone` | Include branches whose remote was deleted (squash merges) |
| `--gc` | Run `git gc` in those repositories afterwards |
| `--force` | Clean caches of apps that are running |
| `--install-agent` / `--uninstall-agent` | Daily launchd job (10:17) |
| `--agent-if-low GB` | Threshold used by the daily job (default 100) |

</details>

<details>
<summary><b><code>scripts/devclean-watch.sh</code> commands</b></summary>

| Command | Meaning |
|---|---|
| `now [-t H] [-d N] [-m MB] [-M]` | What was created in the last `H` hours; `-M` includes modified files |
| `snapshot [--if-ac]` | Record folder sizes and free space now |
| `history` | Free-space and swap timeline |
| `diff [-t H] [-m MB]` | Folders that grew the most between two snapshots |
| `install [H]` / `uninstall` | Schedule snapshots every `H` hours (default 2) |

</details>

## FAQ

<details>
<summary><b>Is it safe?</b></summary>

It is built to be conservative, tested against a fake home folder in CI, and open for review. Still, it
deletes files: run the dry run first and read what each row says. If it ever removes something it should
have kept, please [open an issue](https://github.com/Viniciuscarvalho/devclean/issues/new?template=bug_report.md);
those get top priority.

</details>

<details>
<summary><b>Why does macOS say the app cannot be opened?</b></summary>

Releases are ad-hoc signed but not notarized (that needs a paid Apple Developer account). Use the
`xattr` command from the install steps, or **Open Anyway** in System Settings. Building from source avoids
the prompt entirely.

</details>

<details>
<summary><b>Will it be on the Mac App Store?</b></summary>

Possibly never in this form. The App Store requires the sandbox, and DevClean's job is to reach into
`~/Library`, run `git`/`xcrun`, and delete outside its own container. A notarized download and a Homebrew
cask are the more realistic next steps.

</details>

<details>
<summary><b>Does it work on Intel Macs? Older macOS?</b></summary>

It targets macOS 13+. Since 1.6 the download is a universal binary (Apple silicon and Intel). CI builds both,
but the Intel half has not been tried on a real Intel Mac yet; reports are welcome.

</details>

<details>
<summary><b>How do I uninstall it?</b></summary>

```bash
scripts/devclean.sh --uninstall-agent           # daily cleaning job, if you installed it
scripts/devclean-watch.sh uninstall             # hourly history job, if you enabled it
rm -rf /Applications/DevClean.app ~/.devclean   # the app and its history
```

</details>

## Roadmap

- [ ] English localization of the app and script messages
- [ ] Notarized download (Developer ID) and a DMG
- [ ] Homebrew cask (`brew install --cask devclean`)
- [ ] Screenshots in this README
- [ ] More targets: Flutter / Dart, Unity, JetBrains caches, Bazel
- [ ] Per-simulator view with sizes
- [ ] Confirmation on a real Intel Mac

Ideas and cache reports are welcome: see [CONTRIBUTING.md](CONTRIBUTING.md).

## Contributing

Pull requests are welcome. Read [CONTRIBUTING.md](CONTRIBUTING.md) first, especially the
[safety rules](CONTRIBUTING.md#safety-rules). Run `swift test` and `tests/smoke.sh` before opening a PR.

## License

[MIT](LICENSE) © Vinicius Carvalho Marques
