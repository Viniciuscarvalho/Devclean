## What and why

## Checklist
- [ ] `tests/smoke.sh` passes
- [ ] `shellcheck -s bash --severity=warning scripts/*.sh tests/*.sh` is clean
- [ ] The app builds: `scripts/build-app.sh`
- [ ] A new cleaning target exists in **both** `Sources/DevClean/Targets.swift` and `scripts/devclean.sh`
- [ ] The safety rules in [CONTRIBUTING.md](../CONTRIBUTING.md#safety-rules) still hold
- [ ] `CHANGELOG.md` is updated
