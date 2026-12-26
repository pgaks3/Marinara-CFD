#!/usr/bin/env bash
# Runs once inside the imported distro, as root, then exits.
set -euo pipefail
export DEBIAN_FRONTEND=noninteractive

say() { printf '%s\n' "$*"; }

say 'Updating package lists'
apt-get update

say 'Installing transport prerequisites'
apt-get install -y --no-install-recommends curl gnupg ca-certificates

say 'Adding the OpenFOAM repository'
curl -fsSL https://dl.openfoam.com/add-debian-repo.sh | bash

say 'Installing OpenFOAM v2406, gmsh, ffmpeg'
apt-get install -y --no-install-recommends openfoam2406-dev gmsh ffmpeg python3-pip

say 'Installing the gmsh python bindings'
pip3 install --break-system-packages gmsh

say 'Creating the unprivileged user'
id -u cfd >/dev/null 2>&1 || useradd -m -s /bin/bash cfd
echo 'cfd ALL=(ALL) NOPASSWD:ALL' > /etc/sudoers.d/cfd

printf '[user]\ndefault=cfd\n[automount]\nenabled=true\noptions="metadata"\n[interop]\nappendWindowsPath=false\n' > /etc/wsl.conf

say 'Wiring the OpenFOAM environment'
su cfd -c 'printf "\nsource /usr/lib/openfoam/openfoam2406/etc/bashrc\n" >> ~/.bashrc'
chown -R cfd:cfd /home/cfd

say 'Provisioning complete'
