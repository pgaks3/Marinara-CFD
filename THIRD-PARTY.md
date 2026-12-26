# Third-party components

BarrelCFD provisions the following inside a WSL distribution at setup time. It
does not ship them inside the installer; it installs them from the vendor
repositories.

## OpenFOAM v2406

- Licence: GPL-3.0
- Source: https://dl.openfoam.com/source/v2406/
- Project: https://www.openfoam.com/
- Installed by: `src/provision/provision.sh`, package `openfoam2406-dev` from the
  repository added by https://dl.openfoam.com/add-debian-repo.sh

BarrelCFD drives `rhoCentralFoam`, `blockMesh` and `snappyHexMesh` as separate
processes and writes case dictionaries against them. Because the binaries are
installed at setup rather than linked, the corresponding source is the upstream
release above; the exact version is pinned in `provision.sh`.

## gmsh

- Licence: GPL-2.0-or-later
- Source: https://gitlab.onelab.info/gmsh/gmsh
- Installed by: `src/provision/provision.sh`, package `gmsh` and the Python
  bindings via `pip3 install gmsh`

Used by `src/case/parse.py` to read STEP files.

## ffmpeg

- Licence: LGPL-2.1-or-later
- Source: https://ffmpeg.org/download.html
- Installed by: `src/provision/provision.sh`

Used to encode the per-shot overview video. Absence is not fatal.

## three.js

- Licence: MIT
- Source: https://github.com/mrdoob/three.js
- Vendored as an npm dependency

Used by `src/ui/screens/preview.ts` for the model preview.