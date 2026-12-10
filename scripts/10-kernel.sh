#!/bin/bash
# Build mainline kernel + Nura (ex-postmarketOS) pipa patches. Runs INSIDE pipa-builder.
# /work = case-sensitive docker volume, /proj = project dir (bind mount), /out = outputs
set -euo pipefail
KVER="${KVER:-7.3.8}"
J="$(nproc)"
cd /work
exec 9>/work/.kernel.lock; flock -n 9 || { echo "another kernel build is running"; exit 9; }
MAJ="${KVER%%.*}"
BASE="https://cdn.kernel.org/pub/linux/kernel/v$MAJ.x"
curl -fsSL --retry 5 "$BASE/sha256sums.asc" -o sha256sums.asc
verify() { grep " linux-$KVER.tar.xz\$" sha256sums.asc | sha256sum -c --status -; }
if ! { [ -f "linux-$KVER.tar.xz" ] && verify; }; then
  curl -fsSL --retry 8 --retry-all-errors -C - -o "linux-$KVER.tar.xz" "$BASE/linux-$KVER.tar.xz" || true
  verify || { rm -f "linux-$KVER.tar.xz"; curl -fsSL --retry 8 --retry-all-errors -o "linux-$KVER.tar.xz" "$BASE/linux-$KVER.tar.xz"; verify; }
fi
echo "linux-$KVER.tar.xz sha256 OK"
rm -rf "linux-$KVER" && tar xf "linux-$KVER.tar.xz"
cd "linux-$KVER"

echo "== applying patches"
fail=0
MM="$(cut -d. -f1,2 <<<"$KVER")"
PDIR="/proj/kernel/patches-$MM"
[ -d "$PDIR" ] || { echo "no patch set for $MM (have: $(ls /proj/kernel | grep patches-))"; exit 3; }
echo "== patch set $PDIR"
for p in "$PDIR"/*.patch; do
  if patch -p1 -N --dry-run -s < "$p" >/dev/null 2>&1; then
    patch -p1 -N -s < "$p"; echo "ok   $(basename "$p")"
  else
    echo "FAIL $(basename "$p")"; fail=1
  fi
done
[ "$fail" = 0 ] || { echo "patches failed on $KVER"; exit 3; }

cp /proj/kernel/config-nura-7.2.4 .config
# Extras on top of Nura's config. "SYM=y|m". olddefconfig silently drops options whose
# dependencies are off, so every request is asserted afterwards.
WANT=(
  TCP_CONG_ADVANCED=y TCP_CONG_BBR=m NET_SCH_FQ=m NET_SCH_FQ_CODEL=m NET_SCH_CAKE=m  # server networking
  IKCONFIG=y IKCONFIG_PROC=y                                                       # /proc/config.gz
  VIRTIO_MENU=y VIRTIO_PCI=y                                                       # QEMU smoke test (scripts/60)
  TYPEC_DP_ALTMODE=m                                                               # USB-C DP Alt Mode (monitor via hub); =m keeps vmlinux BTF stable
  MODULE_ALLOW_BTF_MISMATCH=y                                                      # a rebuilt vmlinux must not stop old modules (panel, wifi) from loading
  ARM64_PSEUDO_NMI=y SOFTLOCKUP_DETECTOR=y HARDLOCKUP_DETECTOR=y                   # backtrace of a hard-locked CPU (needs irqchip.gicv3_pseudo_nmi=1)
  BT_RFCOMM=m                                                                      # Bluetooth headsets: HFP (mic) runs over RFCOMM
)
for kv in "${WANT[@]}"; do
  case "${kv#*=}" in y) ./scripts/config --enable "${kv%=*}";; m) ./scripts/config --module "${kv%=*}";; esac
done
./scripts/config --set-str LOCALVERSION "-pipa" --disable LOCALVERSION_AUTO
make LLVM=1 olddefconfig
bad=0
for kv in "${WANT[@]}"; do
  grep -qx "CONFIG_$kv" .config || { echo "config: CONFIG_$kv was dropped by olddefconfig (missing dependency?)"; bad=1; }
done
[ "$bad" = 0 ] || exit 4
make LLVM=1 -j"$J" all   # vmlinuz.efi (EFI zboot) + modules + dtbs

KREL="$(make -s LLVM=1 kernelrelease)"
OUT=/out/kernel; rm -rf "$OUT"; mkdir -p "$OUT/boot/dtbs"
make LLVM=1 modules_install INSTALL_MOD_PATH="$OUT/usr" INSTALL_MOD_STRIP=1
make LLVM=1 dtbs_install INSTALL_DTBS_PATH="$OUT/boot/dtbs"
rm -f "$OUT"/usr/lib/modules/*/build "$OUT"/usr/lib/modules/*/source
cp arch/arm64/boot/vmlinuz.efi "$OUT/boot/vmlinuz-pipa"
cp .config "$OUT/boot/config-$KREL"
echo "$KREL" > "$OUT/kernel.release"
ls "$OUT"/boot/dtbs/qcom/ | grep pipa
echo "== kernel $KREL done"
