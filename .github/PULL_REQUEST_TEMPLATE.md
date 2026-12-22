## What and why

## Checklist
- [ ] `swift test` and `tests/smoke.sh` pass
- [ ] `shellcheck -s bash --severity=warning scripts/*.sh tests/*.sh` is clean
- [ ] The app builds: `scripts/build-app.sh`
- [ ] A new or changed rule lives in `Sources/DevCleanCore` and has a test for what is **kept**
- [ ] The safety rules in [CONTRIBUTING.md](../CONTRIBUTING.md#safety-rules) still hold
- [ ] `CHANGELOG.md` is updated
