# BarrelCFD

Windows case builder for OpenFOAM barrel and suppressor studies.

## Status

- [x] Backend abstraction (wsl, bluecfd, mock)
- [x] POSIX quoting, path translation, cancellable jobs
- [x] Solver facade with residual and Courant parsing
- [ ] Case writer
- [ ] STEP parse and role assignment
- [ ] UI shell
- [ ] WSL provisioning
- [ ] Installer

## Prerequisites

- Windows 10 21H2+ or Windows 11
- Node 22+
- PowerShell 7+

## Verify

    npm install
    npm run typecheck
    npm run selftest

The selftest covers quoting, path translation, event parsing and cancellation.
If it fails, nothing downstream is trustworthy.
