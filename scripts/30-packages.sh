#!/bin/bash
# Build local pacman packages (hexagonrpcd, firmware) as an unprivileged user. Runs INSIDE pipa-builder.
set -euo pipefail
pacman -S --needed --noconfirm --disable-sandbox meson ninja >/dev/null
id builder &>/dev/null || useradd -m builder
rm -rf /work/pkgbuilds && cp -r /proj/pkgbuilds /work/pkgbuilds && chown -R builder: /work/pkgbuilds
mkdir -p /out/pkgs
for d in /work/pkgbuilds/*/; do
  ( cd "$d" && su builder -c "makepkg -f --nodeps --noconfirm --skippgpcheck" )
  cp "$d"/*.pkg.tar.* /out/pkgs/
done
ls -la /out/pkgs
