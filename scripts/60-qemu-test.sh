#!/bin/bash
# Smoke test of the boot chain in QEMU (aarch64 virt, TCG) with the SAME U-Boot release built for qemu_arm64:
#   U-Boot EFI -> systemd-boot (devicetree directive) -> EFI zboot kernel -> initramfs -> PARTLABEL=userdata -> systemd
# Disk uses 4096-byte logical sectors like the tablet's UFS. Pipa hardware itself is not emulated.
set -euo pipefail
PROFILE="${PROFILE:-gnome}"; T=/work/qemu-test; I=/out/images/$PROFILE
pacman -S --needed --noconfirm --disable-sandbox qemu-system-aarch64 >/dev/null
mkdir -p "$T" && cd "$T"

if [ ! -f u-boot-qemu.bin ]; then
  rm -rf ub && cp -r /work/u-boot ub && cd ub
  make -s mrproper && make -s qemu_arm64_defconfig
  ./scripts/config --disable CONFIG_TOOLS_KWBIMAGE --disable CONFIG_TOOLS_FIT_SIGNATURE --disable CONFIG_TOOLS_LIBCRYPTO
  make -s olddefconfig && make -s -j"$(nproc)"
  cp u-boot.bin ../u-boot-qemu.bin; cd .. && rm -rf ub
fi

QEMU=(qemu-system-aarch64 -M virt -cpu cortex-a76 -smp 4 -m 3072 -nographic -no-reboot)
"${QEMU[@]}" -machine dumpdtb=virt.dtb >/dev/null 2>&1
# virt's PL061 GPIO (AMBA primecell) faults this SoC-tailored kernel in amba_read_periphid;
# pipa has no such block (Qualcomm TLMM), so disable it for the smoke test only
fdtput -t s virt.dtb /pl061@9030000 status disabled

# ESP copy with a test entry: same kernel/initramfs, devicetree = QEMU's own DT
cp "$I/esp.img" esp.img
cat > qemu.conf <<'EOF'
title      qemu smoke test
linux      /vmlinuz-pipa
initrd     /initramfs-pipa.img
devicetree /virt.dtb
options    root=PARTLABEL=userdata rw rootwait earlycon=pl011,0x9000000 console=ttyAMA0 ignore_loglevel systemd.unit=multi-user.target
EOF
mcopy -o -i esp.img virt.dtb ::/virt.dtb
mcopy -o -i esp.img qemu.conf ::/loader/entries/qemu.conf
printf 'default qemu.conf\ntimeout 1\n' > loader.conf && mcopy -o -i esp.img loader.conf ::/loader/loader.conf

simg2img "$I/rootfs.simg" root.img
esp_s=$(( $(stat -c%s esp.img) / 4096 )); root_s=$(( $(stat -c%s root.img) / 4096 ))
total=$(( 256 + esp_s + root_s + 256 ))
rm -f disk.img && truncate -s $(( total * 4096 )) disk.img
sfdisk -q --sector-size 4096 disk.img <<EOF
label: gpt
first-lba: 6
start=256, size=$esp_s, type=uefi, name=rawdump
start=$(( 256 + esp_s )), size=$root_s, type=linux, name=userdata
EOF
dd if=esp.img  of=disk.img bs=4096 seek=256 conv=notrunc status=none
dd if=root.img of=disk.img bs=4096 seek=$(( 256 + esp_s )) conv=notrunc status=none
od -A n -t c -j 4096 -N 8 disk.img | grep -q "E   F   I" || { echo "GPT not at 4096"; exit 6; }
rm -f root.img

timeout "${QEMU_TIMEOUT:-900}" "${QEMU[@]}" -bios u-boot-qemu.bin \
  -drive if=none,file=disk.img,format=raw,id=d \
  -device virtio-blk-pci,drive=d,logical_block_size=4096,physical_block_size=4096 \
  -netdev user,id=n -device virtio-net-pci,netdev=n \
  > /out/qemu-$PROFILE.log 2>&1 &
pid=$!
while kill -0 $pid 2>/dev/null; do
  grep -qaE 'login:|Kernel panic|Failed to start|emergency mode' /out/qemu-$PROFILE.log && break
  sleep 5
done
sleep 20; kill $pid 2>/dev/null || true; wait $pid 2>/dev/null || true

L=/out/qemu-$PROFILE.log
check() { if grep -qaE "$2" "$L"; then echo "PASS  $1"; else echo "FAIL  $1"; fi; }
check "U-Boot EFI started"          'U-Boot 20'
check "systemd-boot loaded entry"   'qemu smoke test|systemd-boot|EFI stub'
check "kernel booted"               'Linux version 7\.'
check "initramfs mounted root"      'Reached target .*(Initrd Root File System|Switch Root)|Switching root'
check "systemd userspace reached"   'Reached target .*Multi-User System|login:'
echo "--- failed units:"; grep -aE 'FAILED|Failed to start' "$L" | sed 's/\x1b\[[0-9;]*m//g' | sort -u | head -30 || true
