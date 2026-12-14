# Security policy

DevClean deletes files, so a flaw can mean data loss. Please report these privately.

## Reporting

Use GitHub's private vulnerability reporting:
<https://github.com/Viniciuscarvalho/devclean/security/advisories/new>

Please include the macOS version, the DevClean version, and the exact steps.

## What counts

- Deleting anything outside `$HOME` or a project root the user selected.
- Following a symlink out of an allowed folder.
- Removing a git worktree, project artifact or simulator that the safety rules say must be kept.
- Command injection through file names, paths or environment values.

## Supported versions

Only the latest release receives fixes.

## Notes

- The app is **ad-hoc signed** and **not notarized** yet; see the README for how to open it.
- DevClean makes no network requests and sends no telemetry.
