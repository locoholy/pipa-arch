# Native aarch64 Arch Linux ARM build environment (runs on Apple Silicon without QEMU)
FROM alarm-raw:latest
COPY mirrorlist /etc/pacman.d/mirrorlist
RUN pacman-key --init && pacman-key --populate archlinuxarm \
 && sed -i -e 's/^#\?ParallelDownloads.*/ParallelDownloads = 8/' -e '/^\[options\]/a DisableSandbox' /etc/pacman.conf \
 && pacman -Syu --noconfirm --needed \
      base-devel git bc cpio kmod zstd xz wget curl python python-setuptools python-pyelftools \
      clang lld llvm rust rust-bindgen rust-src pahole \
      dtc swig gnutls openssl flex bison \
      arch-install-scripts dosfstools mtools e2fsprogs gptfdisk android-tools \
 && pacman -Scc --noconfirm
WORKDIR /work
