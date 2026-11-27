# Arch Linux ARM for Xiaomi Pad 6 (pipa)

Reproducible build kit: current kernel.org stable kernel with the device patches maintained by the
Nura (formerly postmarketOS) xiaomi-pipa port, mainline U-Boot as UEFI, systemd-boot, and a plain
Arch Linux ARM userspace. Pick your desktop: `gnome`, `plasma` or `tty`.

Everything is built from source on an Apple Silicon Mac (or any aarch64/x86 host with Docker) natively
in an Arch Linux ARM container. Vendor firmware is downloaded at build time from
[pipa-mainline/xiaomi-pipa-firmware](https://github.com/pipa-mainline/xiaomi-pipa-firmware) at a pinned
commit and checked against a sha512; it is not stored in this repository.

## Boot chain

```
Xiaomi ABL ──> boot_a/b: U-Boot (UEFI) ──> rawdump: ESP, systemd-boot ──> kernel + DTB + initramfs
                                                                          └─> userdata: ext4 root
```

`dtbo` is erased: the stock Android overlays break a mainline kernel.

## Hardware status

Inherited from the Nura port (kernel 7.2.x patchset): display (CSOT and Tianma panels), touch,
stylus, keyboard cover, GPU (freedreno, OpenGL + Vulkan), Wi-Fi and Bluetooth (QCA6390), audio,
battery and charging, USB OTG, DP alt mode, hall sensor. Partial: rear camera, accelerometer and
light sensor (break after suspend, see Troubleshooting). Not working: front camera.

## Build

```sh
docker import dl/ArchLinuxARM-aarch64-latest.tar.gz alarm-raw:latest   # verify the .sig first
docker build -t pipa-builder -f builder.Dockerfile .
./run.sh 10-kernel                # KVER=7.3.6 by default
./run.sh 20-uboot
./run.sh 30-packages
./run.sh 40-rootfs PROFILE=gnome EXTRA_PKGS="docker docker-compose base-devel" TZ_=Europe/Berlin
./run.sh 50-image  PROFILE=gnome
```

Images land in `out/images/<profile>/`.

`40-rootfs` options: `PROFILE`, `EXTRA_PKGS`, `PIPA_USER` / `PIPA_PASS` (default `pipa`/`pipa`,
password change forced at first login), `HOSTNAME_`, `TZ_`, `LOCALE_`, `ENABLE_SSH=1`,
`WIFI_SSID` / `WIFI_PSK`, `PANEL=csot|tianma` (default boot entry).

## Install

Bootloader must be unlocked. Back up first (Nura wiki: boot OrangeFox once with `fastboot boot`, then
`adb pull` `super`, `boot_a/b`, `dtbo_a/b`). Then, in fastboot:

```sh
cd out/images/gnome && ./flash.sh
```

The wrong panel shows a black screen: choose the other entry in the boot menu with the volume keys.
To go back to Android, flash Xiaomi's fastboot ROM with `flash_all.sh` (never `flash_all_lock.sh`).

## Troubleshooting

- Sensors dead after resume: `sudo systemctl restart hexagonrpcd-sdsp iio-sensor-proxy`.
- GTK apps artifacting: `echo GSK_RENDERER=gl | sudo tee -a /etc/environment`.
- HDMI/DP monitor not detected: unplug the monitor's power before connecting the cable.
- Never run `qbootctl` to switch slots: it can brick into a fastboot loop (fix: reflash `gpt_both*.bin`).

## Credits

Kernel patches, device configs and boot recipe: the Nura / postmarketOS `xiaomi-pipa` maintainers
(Felix Niederer, bluebunny, adomerle and the pipa-mainline contributors). Firmware extraction:
pipa-mainline. Arch packaging ideas: maakiopus/PKGBUILDs-pipa. Community docs: rr1111/pipa-linux-wiki.
