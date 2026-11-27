#!/usr/bin/env bash
# Run a build step inside the native aarch64 builder container.
#   ./run.sh 10-kernel            ./run.sh 40-rootfs PROFILE=gnome EXTRA_PKGS="docker"
set -euo pipefail
cd "$(dirname "$0")"
step="$1"; shift
envs=(); for kv in "$@"; do envs+=(-e "$kv"); done
mkdir -p out
docker volume create pipa-work >/dev/null
exec docker run --rm --privileged \
  -v pipa-work:/work -v pipa-pkgcache:/var/cache/pacman/pkg -v "$PWD":/proj:ro -v "$PWD/out":/out \
  ${envs[@]+"${envs[@]}"} pipa-builder bash "/proj/scripts/$step.sh"
