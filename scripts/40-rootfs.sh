#!/bin/bash
# Assemble the Arch Linux ARM root filesystem + ESP tree. Runs INSIDE pipa-builder (--privileged).
#
# Env:
#   PROFILE      gnome | plasma | tty            (default gnome)
#   EXTRA_PKGS   extra packages, space separated (e.g. "docker docker-compose base-devel")
#   PIPA_USER / PIPA_PASS   first user (default pipa/pipa, password must be changed at first login)
#   HOSTNAME_    hostname (default pipa)   TZ_  timezone (default UTC)   LOCALE_ (default en_US.UTF-8)
#   ENABLE_SSH   1 to enable sshd (default 0)
#   WIFI_SSID / WIFI_PSK    optional, preconfigured NetworkManager connection
#   PANEL        csot | tianma  default boot entry (default csot; the other one is in the menu)
#   SSH_PUBKEY   optional public key for root (implies sshd); never commit it
set -euo pipefail
PROFILE="${PROFILE:-gnome}"; PIPA_USER="${PIPA_USER:-pipa}"; PIPA_PASS="${PIPA_PASS:-pipa}"
HOSTNAME_="${HOSTNAME_:-pipa}"; TZ_="${TZ_:-UTC}"; LOCALE_="${LOCALE_:-en_US.UTF-8}"
ENABLE_SSH="${ENABLE_SSH:-0}"; PANEL="${PANEL:-csot}"
[ -f "/proj/profiles/$PROFILE.txt" ] || { echo "unknown profile $PROFILE"; exit 2; }

R=/work/rootfs-$PROFILE; E=/work/esp-$PROFILE
for m in $(findmnt -rno TARGET | grep "^$R" | sort -r); do umount -l "$m" || true; done
rm -rf "$R" "$E"; mkdir -p "$R" "$E"
mount --bind "$R" "$R"   # arch-chroot expects a mountpoint
trap 'umount -R "$R" 2>/dev/null || true' EXIT

pkgs() { sed 's/#.*//' "$@" | tr -s ' \t' '\n' | grep -v '^$'; }
mapfile -t PKGS < <(pkgs /proj/profiles/base.txt "/proj/profiles/$PROFILE.txt"; tr ' ' '\n' <<<"${EXTRA_PKGS:-}" | grep -v '^$' || true)

echo "== pacstrap ($PROFILE): ${#PKGS[@]} packages"
# Download into the persistent cache first; retries resume partial files after network drops
pacman -Sy --noconfirm --disable-sandbox >/dev/null
for i in 1 2 3 4 5 6 7 8; do
  pacman -Sw --noconfirm --disable-sandbox "${PKGS[@]}" >/dev/null 2>&1 && break
  echo "   download attempt $i failed, retrying"; sleep 5
done
for i in 1 2 3; do
  pacstrap -c -C /etc/pacman.conf -M "$R" "${PKGS[@]}" && break
  echo "   pacstrap attempt $i failed, retrying"; sleep 5
done
[ -x "$R/usr/bin/pacman" ] || { echo "pacstrap failed"; exit 5; }
echo "== local packages"
mkdir -p "$R/var/tmp/pkgs" && cp /out/pkgs/*.pkg.tar.* "$R/var/tmp/pkgs/"
arch-chroot "$R" sh -c 'pacman --noconfirm --disable-sandbox -U /var/tmp/pkgs/*.pkg.tar.* && rm -rf /var/tmp/pkgs'

echo "== waiting for kernel build"
for i in $(seq 1 360); do [ -f /out/kernel/kernel.release ] && break; sleep 10; done
KREL="$(cat /out/kernel/kernel.release)"
echo "== kernel $KREL"
mkdir -p "$R/usr/lib/modules"
cp -a /out/kernel/usr/lib/modules/"$KREL" "$R/usr/lib/modules/"
mkdir -p "$R/boot/dtbs/qcom"
cp /out/kernel/boot/vmlinuz-pipa "$R/boot/"
cp /out/kernel/boot/dtbs/qcom/sm8250-xiaomi-pipa*.dtb "$R/boot/dtbs/qcom/"
cp /out/kernel/boot/config-"$KREL" "$R/boot/"

echo "== overlay"
cp -a /proj/overlay/. "$R/"
# iio-sensor-proxy preload (see overlay/etc/systemd/system/iio-sensor-proxy.service.d)
mkdir -p "$R/usr/local/lib"
gcc -O2 -fPIC -shared -Wall -o "$R/usr/local/lib/pipa-iio-delay.so" "$R/usr/local/src/pipa-iio-delay.c" $(pkg-config --cflags --libs gio-2.0) -ldl
sed -i "s/@KREL@/$KREL/" "$R/etc/mkinitcpio.d/linux-pipa.preset"

cat > "$R/etc/fstab" <<'EOF'
# <device>            <dir>  <type> <options>                                   <dump> <fsck>
PARTLABEL=userdata    /      ext4   rw,noatime,x-systemd.growfs                 0 1
PARTLABEL=rawdump     /boot  vfat   rw,noatime,umask=0077,x-systemd.automount   0 2
EOF

SERVICES="$(cat /proj/profiles/base.services "/proj/profiles/$PROFILE.services" | tr -s " \n" "  ")"
[ -n "${SSH_PUBKEY:-}" ] && ENABLE_SSH=1
[ "$ENABLE_SSH" = 1 ] && SERVICES="$SERVICES sshd"
[[ " ${EXTRA_PKGS:-} " == *" docker "* ]] && SERVICES="$SERVICES docker.socket"   # on demand: no daemon until first use

arch-chroot "$R" /bin/bash -euo pipefail -c "
  sed -i 's/^#\(en_US.UTF-8\)/\1/; s/^#\($LOCALE_\)/\1/' /etc/locale.gen && locale-gen >/dev/null
  # this kernel has no Landlock: pacman's sandbox fails (switching to sandbox user 'alpm' failed)
  grep -q '^DisableSandboxFilesystem' /etc/pacman.conf || sed -i '/^\[options\]/a DisableSandboxFilesystem\nDisableSandboxSyscalls' /etc/pacman.conf
  echo LANG=$LOCALE_ > /etc/locale.conf
  ln -sf /usr/share/zoneinfo/$TZ_ /etc/localtime
  echo $HOSTNAME_ > /etc/hostname
  systemd-sysusers >/dev/null
  pacman-key --init >/dev/null && pacman-key --populate archlinuxarm >/dev/null
  useradd -m -G wheel,video,audio,input,network $PIPA_USER
  echo '$PIPA_USER:$PIPA_PASS' | chpasswd
  [ '$PIPA_PASS' = pipa ] && chage -d 0 $PIPA_USER || true
  passwd -l root >/dev/null
  echo '%wheel ALL=(ALL:ALL) ALL' > /etc/sudoers.d/10-wheel && chmod 440 /etc/sudoers.d/10-wheel
  getent group docker >/dev/null && usermod -aG docker $PIPA_USER || true
  systemctl enable $SERVICES
  systemctl --global enable pipa-powerkey.service
  chown $PIPA_USER: /etc/pipa-charge-limit   # written by the quick-settings toggle (pipa-charge-limit@pipa)
  # s2idle resume is not reliable on pipa yet: no system sleep, the power key only blanks the screen
  systemctl mask suspend.target hibernate.target hybrid-sleep.target sleep.target
  command -v dconf >/dev/null && dconf update || true
  mkinitcpio -p linux-pipa
"

if [ -n "${SSH_PUBKEY:-}" ]; then
  install -d -m700 "$R/root/.ssh"; printf '%s\n' "$SSH_PUBKEY" > "$R/root/.ssh/authorized_keys"; chmod 600 "$R/root/.ssh/authorized_keys"
  install -d "$R/etc/ssh/sshd_config.d"; printf 'PermitRootLogin prohibit-password\nPubkeyAuthentication yes\n' > "$R/etc/ssh/sshd_config.d/99-pipa-key.conf"
fi

if [ -n "${WIFI_SSID:-}" ]; then
  f="$R/etc/NetworkManager/system-connections/$WIFI_SSID.nmconnection"
  printf '[connection]\nid=%s\ntype=wifi\n\n[wifi]\nssid=%s\nmode=infrastructure\n\n[wifi-security]\nkey-mgmt=wpa-psk\npsk=%s\n\n[ipv4]\nmethod=auto\n\n[ipv6]\nmethod=auto\n' \
    "$WIFI_SSID" "$WIFI_SSID" "$WIFI_PSK" > "$f"; chmod 600 "$f"
fi

echo "== ESP (systemd-boot)"
mkdir -p "$E/EFI/BOOT" "$E/EFI/systemd" "$E/loader/entries"
cp "$R/usr/lib/systemd/boot/efi/systemd-bootaa64.efi" "$E/EFI/BOOT/BOOTAA64.EFI"
cp "$R/usr/lib/systemd/boot/efi/systemd-bootaa64.efi" "$E/EFI/systemd/"
cp -a "$R/boot/." "$E/"
# clk/pd_ignore_unused: keep the display clocks/power domains the bootloader left on
# gicv3_pseudo_nmi: NMI watchdog backtraces of hard-locked CPUs (ARM64_PSEUDO_NMI in 10-kernel.sh)
# *lockup_panic + panic=10: a frozen kernel panics, the trace lands in ramoops (DT ramoops@b0000000,
# read /sys/fs/pstore after reboot) and the device reboots itself instead of hanging on a stale frame
CMDLINE="root=PARTLABEL=userdata rw rootwait clk_ignore_unused pd_ignore_unused irqchip.gicv3_pseudo_nmi=1 sysctl.kernel.panic_on_rcu_stall=1 softlockup_panic=1 sysctl.kernel.hardlockup_panic=1 panic=10 quiet loglevel=3"
for p in csot tianma; do
cat > "$E/loader/entries/arch-pipa-$p.conf" <<EOF
title      Arch Linux ARM ($p panel)
linux      /vmlinuz-pipa
initrd     /initramfs-pipa.img
devicetree /dtbs/qcom/sm8250-xiaomi-pipa-$p.dtb
options    $CMDLINE
EOF
done
printf 'default arch-pipa-%s.conf\ntimeout 3\nconsole-mode max\neditor no\n' "$PANEL" > "$E/loader/loader.conf"
# /boot is the ESP mount point on the device
rm -rf "$R/boot" && mkdir "$R/boot"
du -sh "$R" "$E"
echo "== rootfs $PROFILE done"
