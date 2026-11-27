#!/bin/bash
# Mainline U-Boot as a secondary bootloader in the Android boot partition -> provides UEFI.
# Recipe: Nura wiki "Xiaomi Pad 6 (xiaomi-pipa)". Runs INSIDE pipa-builder.
set -euo pipefail
UBOOT_TAG="${UBOOT_TAG:-v2026.10}"
cd /work
rm -rf u-boot
git clone -q --depth=1 --branch "$UBOOT_TAG" https://source.denx.de/u-boot/u-boot.git
cd u-boot
echo "u-boot $(git rev-parse HEAD) ($UBOOT_TAG)"

# Map userdata as a block device in preboot (lets U-Boot also find a full-disk image
# inside userdata, Nura-style). Plain partitions (our ESP on rawdump) are scanned anyway.
sed -i 's/^preboot=.*$/preboot=scsi scan; part start scsi 0 userdata userdata_start; part size scsi 0 userdata userdata_size; blkmap create root; blkmap map root 0 0x${userdata_size} linear scsi 0 0x${userdata_start}/' board/qualcomm/qcom-phone.env
grep '^preboot=' board/qualcomm/qcom-phone.env

make -s qcom_defconfig qcom-phone.config
./scripts/config --enable CONFIG_BLKMAP --enable CONFIG_CMD_BLKMAP
# host tools only; OpenSSL 4 dropped the ENGINE API that fdt_add_pubkey links against
./scripts/config --disable CONFIG_TOOLS_KWBIMAGE --disable CONFIG_TOOLS_FIT_SIGNATURE --disable CONFIG_TOOLS_LIBCRYPTO
./scripts/config --set-str CONFIG_DEFAULT_DEVICE_TREE "qcom/sm8250-xiaomi-pipa"
make -s olddefconfig
grep -q "^CONFIG_TOOLS_LIBCRYPTO=y" .config && { echo "TOOLS_LIBCRYPTO still selected"; exit 4; }
make -s -j"$(nproc)"

gzip -9nf u-boot-nodtb.bin
cat u-boot-nodtb.bin.gz u-boot.dtb > u-boot-xiaomi-pipa.bin
mkdir -p /out/uboot
mkbootimg --kernel u-boot-xiaomi-pipa.bin --pagesize 4096 -o /out/uboot/u-boot-xiaomi-pipa.img
cp .config /out/uboot/uboot.config
ls -la /out/uboot
