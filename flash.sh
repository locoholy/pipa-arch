#!/usr/bin/env bash
# Flash Arch Linux ARM to a Xiaomi Pad 6 (pipa) in fastboot mode. macOS / Linux.
# Layout:  boot_ab  <- U-Boot (UEFI)    dtbo_ab <- erased (stock overlays break mainline)
#          rawdump  <- ESP (systemd-boot, kernel, initramfs, dtbs)    userdata <- root ext4
# Android is wiped (userdata). Restore stock with Xiaomi's fastboot ROM (flash_all.sh, never flash_all_lock.sh).
set -euo pipefail
cd "$(dirname "$0")"
command -v fastboot >/dev/null || { echo "fastboot not found (brew install android-platform-tools)"; exit 1; }

sha256sum -c SHA256SUMS 2>/dev/null || shasum -a 256 -c SHA256SUMS

prod=$(fastboot getvar product 2>&1 | awk '/^product:/{print $2}')
[ "$prod" = pipa ] || { echo "connected device is '$prod', expected 'pipa'"; exit 1; }
unlocked=$(fastboot getvar unlocked 2>&1 | awk '/^unlocked:/{print $2}')
[ "$unlocked" = yes ] || { echo "bootloader is locked"; exit 1; }

esp_bytes=$(stat -f%z esp.img 2>/dev/null || stat -c%s esp.img)
part_hex=$(fastboot getvar partition-size:rawdump 2>&1 | awk '/partition-size:rawdump:/{print $2}')
[ -n "$part_hex" ] || { echo "cannot read rawdump size"; exit 1; }
part_bytes=$(( part_hex ))
echo "rawdump: $part_bytes bytes, esp.img: $esp_bytes bytes"
[ "$esp_bytes" -le "$part_bytes" ] || { echo "esp.img does not fit rawdump; rebuild with smaller ESP_MB"; exit 1; }

echo "This ERASES Android userdata on the tablet. Type YES to continue:"
read -r ans; [ "$ans" = YES ] || exit 1

fastboot erase dtbo_a
fastboot erase dtbo_b
fastboot flash boot_a u-boot-xiaomi-pipa.img
fastboot flash boot_b u-boot-xiaomi-pipa.img
fastboot flash rawdump esp.img
fastboot flash userdata rootfs.simg
fastboot reboot
echo "Done. Wrong panel = black screen: pick the other entry in the boot menu (volume keys + power)."
