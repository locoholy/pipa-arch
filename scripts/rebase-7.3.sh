#!/bin/bash
# One-off: rebase Nura's 7.2.4 pipa patchset onto 7.3.x, emit kernel/patches-7.3 via /out.
#  - 0005 (DSC slice_per_pkt) and 0011 (q6afe clk vote) are upstream in 7.3 -> dropped
#  - 0001: upstream sm8250-xiaomi-pipa.dts changed in 7.3 -> remove it ourselves, apply the rest,
#          and carry the 7.3 fix of swapped USB QMP PHY supplies into the common dtsi
#  - 0006: drm/panel Makefile context moved -> insert the object line by hand
set -euo pipefail
KVER="${KVER:-7.3.6}"
P=/proj/kernel/patches
cd /work && rm -rf rebase && mkdir rebase && cd rebase
tar xf "/work/linux-$KVER.tar.xz" && cd "linux-$KVER"
git init -q && git config user.name "locoholy" && git config user.email "68823405+locoholy@users.noreply.github.com"
git add -A >/dev/null && git commit -qm "v$KVER"

am() {
  if head -1 "$1" | grep -q '^From '; then git am -q --keep-cr "$1"
  else  # bare diff in pmaports (no mbox header): apply and record provenance, no invented author
    git apply "$1" && git add -A
    git commit -q -m "$(basename "$1" .patch | sed 's/^[0-9]*-//; s/-/ /g')

Origin: pmaports device/testing/linux-xiaomi-pipa/$(basename "$1")
(bare diff upstream, original authorship not recorded there)"
  fi
  echo "am   $(basename "$1")"
}

# 0001
D=arch/arm64/boot/dts/qcom
git apply --exclude="$D/sm8250-xiaomi-pipa.dts" "$P"/0001-*.patch
git rm -q "$D/sm8250-xiaomi-pipa.dts"
python3 - "$D/sm8250-xiaomi-pipa-common.dtsi" <<'EOF'
import sys,re
p=sys.argv[1]; s=open(p).read()
old="&usb_1_qmpphy {\n\tvdda-phy-supply = <&vreg_l9a_1p2>;\n\tvdda-pll-supply = <&vreg_l18a_0p9>;"
new="&usb_1_qmpphy {\n\tvdda-phy-supply = <&vreg_l18a_0p9>;\n\tvdda-pll-supply = <&vreg_l9a_1p2>;"
assert s.count(old)==1, "qmpphy block not found"
open(p,"w").write(s.replace(old,new))
EOF
git add -A
msg=$(sed -n '/^Subject:/,/^---$/p' "$P"/0001-*.patch | sed '1s/^Subject: \[PATCH\] //;$d')
author=$(sed -n 's/^From: //p' "$P"/0001-*.patch | head -1)
git commit -q --author="$author" -m "$msg

[pipa-arch: rebased on $KVER; upstream sm8250-xiaomi-pipa.dts removed here;
 carries the 7.3 fix that swaps usb_1_qmpphy vdda-phy/vdda-pll supplies]"
echo "am   0001 (rebased)"

for n in 0002 0003 0004; do am "$P"/$n-*.patch; done

# 0006
# Kconfig needs fuzz (context moved), Makefile hunk is rejected and fixed by hand below
patch -p1 -F3 -s --no-backup-if-mismatch -r - < "$P"/0006-*.patch || true
git checkout -q -- drivers/gpu/drm/panel/Makefile
grep -q "config DRM_PANEL_NOVATEK_NT36532" drivers/gpu/drm/panel/Kconfig
test -f drivers/gpu/drm/panel/panel-novatek-nt36532.c
sed -i '/^obj-$(CONFIG_DRM_PANEL_NOVATEK_NT36523) += panel-novatek-nt36523.o$/a obj-$(CONFIG_DRM_PANEL_NOVATEK_NT36532) += panel-novatek-nt36532.o' drivers/gpu/drm/panel/Makefile
grep -q NT36532 drivers/gpu/drm/panel/Makefile
git add -A
msg=$(sed -n '/^Subject:/,/^---$/p' "$P"/0006-*.patch | sed '1s/^Subject: \[PATCH\] //;$d')
author=$(sed -n 's/^From: //p' "$P"/0006-*.patch | head -1)
git commit -q --author="$author" -m "$msg"
echo "am   0006 (rebased)"

for n in 0007 0008 0010 0012 0013 0016 0017 0018; do am "$P"/$n-*.patch; done

rm -rf /out/patches-7.3 && mkdir -p /out/patches-7.3
git format-patch -q --no-signature -o /out/patches-7.3 HEAD~13
ls /out/patches-7.3
