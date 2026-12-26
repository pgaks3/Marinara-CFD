# BarrelCFD

A Windows case builder for OpenFOAM barrel and suppressor studies, aimed at
designers rather than CFD engineers. You load a STEP file, confirm what the
parser found, choose a cartridge and material, and get a verdict in designer
language: will the wall survive the string, and does the gas go where the
geometry says it should.

## Status

Early. The UI, case writer, burst loop, verdict and history round trip work
against a mock backend. Real solving needs the WSL provisioning step, which is
written but has not yet been run end to end.

- [x] Backend abstraction (wsl, bluecfd, mock)
- [x] POSIX quoting, path translation, cancellable jobs
- [x] Case writer, burst loop, verdict, area report
- [x] Review, run and setup screens
- [x] History, restore, diagnostics
- [ ] STEP parse against real gmsh
- [ ] Provisioning verified on a clean machine
- [ ] Installer

## Prerequisites

- Windows 10 21H2+ or Windows 11
- Node 22+
- PowerShell 7+ (the bootstrap scripts declare it; the fix scripts run on 5.1)
- WSL2 with virtualisation enabled, for anything past the mock

## Build

    npm ci
    npm run typecheck
    npm run build
    npm run dev

`npm run dev` builds and launches. The mock backend is used automatically in
development when WSL is unavailable, with a fixed three-baffle stand-in model so
the interface can be exercised without OpenFOAM.

## Verify

    npm run selftest

Covers quoting, path translation, event parsing, cancellation, verdict ordering,
pathway split and merge, and porous coefficients.

## Layout

    src/backend   solver backends and the job runner
    src/case      parser, writer, burst loop, verdict, area report
    src/provision WSL setup, fetch with checksum, diagnostics, uninstall
    src/ui        main process, preload bridge, screens

## Known limits

- Wall temperature comes from the burst model, not from the solver, until
  field output is wired through.
- Peak pressure is not reported yet.
- Twist is recorded in the case but not modelled.

## Licensing

BarrelCFD bundles and drives OpenFOAM (GPL-3.0) and gmsh (GPL-2.0+). See
THIRD-PARTY.md for the source offer.