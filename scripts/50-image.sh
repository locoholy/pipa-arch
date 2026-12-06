#!/bin/bash
# Pack rootfs/ESP into flashable images. No loop devices needed (mkfs -d / mtools). Runs INSIDE pipa-builder.
#   ESP_MB   ESP image size in MiB (default 128; must fit the 'rawdump' partition)
set -euo pipefail
PROFILE="${PROFILE:-gnome}"; ESP_MB="${ESP_MB:-128}"
R=/work/rootfs-$PROFILE; E=/work/esp-$PROFILE; O=/out/images/$PROFILE
rm -rf "$O"; mkdir -p "$O"

# root: ext4, 4K blocks (UFS uses 4096-byte logical sectors); grown to the full partition on first boot
used_mb=$(du -sm "$R" | cut -f1)
root_mb=$(( used_mb * 13 / 10 + 1024 ))
echo "== root.img ${root_mb} MiB (content ${used_mb} MiB)"
truncate -s "${root_mb}M" /work/root.img
mkfs.ext4 -q -F -b 4096 -L arch_root -d "$R" /work/root.img
e2fsck -fn /work/root.img >/dev/null
img2simg /work/root.img "$O/rootfs.simg"
rm -f /work/root.img

# ESP: FAT with 4096-byte logical sectors to match the UFS LUN
echo "== esp.img ${ESP_MB} MiB"
rm -f "$O/esp.img"
mkfs.vfat -S 4096 -n PIPA_ESP -C "$O/esp.img" $(( ESP_MB * 1024 )) >/dev/null
mcopy -s -i "$O/esp.img" "$E"/* ::/
mdir -i "$O/esp.img" -/ ::/loader

cp /out/uboot/u-boot-xiaomi-pipa.img "$O/"
cp /proj/flash.sh "$O/"
( cd "$O" && sha256sum u-boot-xiaomi-pipa.img esp.img rootfs.simg > SHA256SUMS )
ls -la "$O"
