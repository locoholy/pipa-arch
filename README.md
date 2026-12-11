# Arch Linux ARM for Xiaomi Pad 6 (pipa)

A reproducible build kit for running plain Arch Linux ARM on the Xiaomi Pad 6 (Snapdragon 870, SM8250).
Stable kernel.org kernel (7.3.8) plus device patches, mainline U-Boot as UEFI, systemd-boot, and an
ordinary Arch userspace. Pick a desktop: `gnome`, `plasma` or `tty`.

Everything builds from source on an Apple Silicon Mac (or any aarch64/x86 host with Docker) inside an
Arch Linux ARM container. Vendor firmware is downloaded at build time from
[pipa-mainline/xiaomi-pipa-firmware](https://github.com/pipa-mainline/xiaomi-pipa-firmware) at a pinned
commit and checked against a sha512. It is not stored in this repository.

> **Warning.** Installing wipes the tablet (userdata, boot, dtbo). It needs an unlocked bootloader.
> Back up first. You are on your own: this is a hobby project with no warranty.

## Hardware status

Tested daily on a CSOT-panel unit.

| Works | Notes |
|---|---|
| Display, touch, stylus, keyboard cover | CSOT and Tianma panels, separate boot entries |
| GPU | freedreno, OpenGL and Vulkan |
| Wi-Fi, Bluetooth | QCA6390, Wi-Fi power save on |
| Audio | speakers |
| Charging | USB-PD up to 9 V / 3 A |
| Suspend (s2idle) | the SoC reaches real deep sleep (AOSS/CX), power key sleeps and wakes |
| USB-C hubs, Ethernet, DP alt mode | external monitor up to 1080p tested |
| Accelerometer, auto-rotate | sensors released before sleep and restarted after |
| Rear camera | partial |

Not working: front camera.

### Known issues

- **No sleep while a USB-C hub is attached.** Resume from s2idle with the port in host mode times out
  in the USB3/DP combo PHY, and USB, PD and the external monitor stay dead until reboot. So while
  the port is in host mode, `pipa-dock-guard` blocks every sleep path: the power key only locks and
  blanks the screens, and the tablet goes to sleep on its own once the hub is unplugged.
- The external monitor may need a second try after wake (DP link training fails once).
- If a hub with a charger stays silent (no monitor even after reboot), power-cycle the hub: unplug its
  charger for 10 s, plug the charger into the hub first, then the hub into the tablet.

## What the kit adds on top of the Nura patchset

Patches in [`kernel/patches-7.3`](kernel/patches-7.3), each with its reasoning in the commit message:

- **Random hard lockups fixed.** Under memory pressure (a few browser windows) CPU cores froze so
  hard that not even a pseudo-NMI got through, with nothing in the logs. Cause: the 8 MiB ADSP FastRPC
  remote heap in `sm8250.dtsi` is a reusable CMA pool, but `fastrpc` hands the whole region to the
  ADSP through the hypervisor at probe. Linux kept giving those pages to ordinary processes, and the
  first CPU access to one hung the core. The region is now `no-map` (patch 0033, a backport of
  Jianping Li's fix queued in linux-next; drop it on 7.4+).
- **Display.** DSC programmed once per enable instead of every frame (fixes `vblank timeout` stalls),
  DSI PHY power-up fixes, DSC/pingpong pairing, plane and CRTC fixes, DP alt mode enabled.
- **Deep sleep.** CPU memory votes active-only, MDSS register bus vote, camera and display clock
  controllers allowed to power down, a no-op driver for the GPU GMU and unused crypto/RNG disabled
  so interconnect and clock `sync_state` can finish.
- **Audio.** Retry of rejected LPASS votes, bit clock switched off when a stream ends (otherwise the
  ADSP never sleeps again).
- **Charging.** Input current from USB-PD, fast charge current programming, 9 V PD sink, writable
  float voltage so the charge limit is enforced by the charger itself, also in sleep (0034). The
  voltage behind "80 %" is learned per battery: each time the charger stops at it, the fuel gauge
  reading moves it one 10-30 mV step toward the target, never above 4.20 V. USB-C PD PHY reset,
  Hard Reset, and cable-attach wakeup across `s2idle` (0037–0043) so 9 V PD negotiates cleanly on
  boot, replug, and while suspended.
- **CPU and DSPs.** The 3.19 GHz prime core OPP of the SM8250-AC (0036). scm votes the crypto path
  to DDR, without which the CDSP image never passed authentication (0035).
- **Touch.** Use-after-free on shutdown fixed (reboot no longer hangs on a dark screen).

## Build

```sh
docker import dl/ArchLinuxARM-aarch64-latest.tar.gz alarm-raw:latest   # verify the .sig first
docker build -t pipa-builder -f builder.Dockerfile .
./run.sh 10-kernel                # KVER=7.3.8 by default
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

The wrong panel shows a black screen: pick the other entry in the boot menu with the volume keys.
To go back to Android, flash Xiaomi's fastboot ROM with `flash_all.sh` (never `flash_all_lock.sh`).

## Boot chain

```
Xiaomi ABL ──> boot_a/b: U-Boot (UEFI) ──> rawdump: ESP, systemd-boot ──> kernel + DTB + initramfs
                                                                          └─> userdata: ext4 root
```

`dtbo` is erased: the stock Android overlays break a mainline kernel.

## Device tweaks in the image

- Power key works like Android: short press locks and sleeps, long press opens the power menu,
  power + volume down takes a screenshot.
- Charge limit service, RTC offset save/restore, Bluetooth address setup, speaker amp init.
- Sensors are stopped before sleep and restarted after, so the sensor DSP can sleep.

## Troubleshooting

- Sensors dead after resume: `sudo systemctl restart hexagonrpcd-sdsp iio-sensor-proxy`.
- GTK apps artifacting: `echo GSK_RENDERER=gl | sudo tee -a /etc/environment`.
- HDMI/DP monitor not detected: unplug the monitor's power before connecting the cable.
- Never run `qbootctl` to switch slots: it can brick into a fastboot loop (fix: reflash `gpt_both*.bin`).
- Stuck in fastboot after failed boots: `fastboot set_active b` (or `a`).

## Credits

Kernel patches, device configs and boot recipe: the Nura / postmarketOS `xiaomi-pipa` maintainers
(Felix Niederer, bluebunny, adomerle and the pipa-mainline contributors), plus upstream work by
Jianhua Lu, Joel Selvaraj, Dmitry Baryshkov, Val Packett and Nitin Rawat. Original authors are kept
in each patch header. Firmware extraction: pipa-mainline. Arch packaging ideas:
maakiopus/PKGBUILDs-pipa. Community docs: rr1111/pipa-linux-wiki.

## License

GPL-2.0-only, see [LICENSE](LICENSE). Kernel patches carry the license of the files they modify.
