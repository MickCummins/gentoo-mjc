# Gentoo Linux Build Guide — Lenovo Yoga Pro 9i (83L0)

A reproducible, end-to-end installation and optimisation guide for Gentoo Linux on the **Lenovo Yoga Pro 9i (83L0)** (secondary NVMe drive), preserving Windows 11 Pro, Kubuntu 26.10, and Microsoft UEFI Secure Boot keys on NVMe0.

## Architecture & Hardware Blueprint

| Layer | Configuration | Rationale |
| :--- | :--- | :--- |
| **Hardware** | Intel Core Ultra 9 285H (Arrow Lake, 16c) / 32 GiB RAM | Target `-march=native`, `intel_pstate=active`, `thermald` |
| **Graphics & NPU** | Intel Arc 140T (`xe`) + NVIDIA RTX 5060 (`kernel-open` RTD3) + `intel_vpu` | Low idle power on Wayland; PRIME offload on demand; local source NPU UMD + local binary compiler ebuild |
| **Networking & Audio** | Intel Wi-Fi 7 BE201 (`iwlmld`, self-managed) + Core Ultra 200H/200V HD Audio (`sof-hda-dsp` + PipeWire) | `wpa_supplicant` with `USE="tkip"` for WPA1/WPA2 APs; PipeWire `sound-server` + `pipewire-alsa` |
| **Storage & FS** | Secondary NVMe (`/dev/nvme1n1`): 1 GiB `/efi`, 64 GiB swap, Btrfs | Subvolumes (`@`, `@home`, `@var_log`, `@var_tmp`, `@snapshots`) with `zstd:1` |
| **Stage3 Seed** | `stage3-amd64-desktop-systemd` | Retains `libstdc++` ABI for NVIDIA userspace & OpenVINO; ships `llvm` & `rust-bin` |
| **Profile** | `local:hardened-selinux-plasma-systemd` | Combines `desktop/plasma/systemd` + `hardened/selinux/systemd` |
| **Toolchain** | Global Clang + `lld` + ThinLTO | Full LLVM speed with clean `gcc.conf` & `no-lto.conf` escape hatches |
| **Kernel** | `sys-kernel/gentoo-kernel` (`LLVM=1`) + config snippets | Automated Dracut initramfs, module signing, and Secure Boot signing |
| **Boot & Security** | GRUB (`secureboot`) + Shim + MOK + SELinux (`targeted`, **`Enforcing`**) | Preserves Lenovo Microsoft UEFI keys; enables Snapper + `grub-btrfs`; custom `local_yoga` v1.6 & `local_kauth` v1.1 policies |
| **Desktop** | Pure Wayland KDE Plasma 6 (`-X`) + PipeWire | No X11 bloat; hardware VA-API/oneVPL decode on Arc 140T |

## Current Build Status & Progress

| Milestone | Status | Notes |
| :--- | :--- | :--- |
| **Phases 1–8.4** | **Complete** | Pure Wayland Plasma 6, Secure Boot/MOK, Snapper + `grub-btrfs`, KWallet SSH, Wi-Fi (`wpa_supplicant` `tkip`), PipeWire speakers + mic, and local `dev-libs/intel-npu-driver-1.39.1` + `dev-libs/intel-npu-compiler-bin-1.39.1` verified |
| **Phase 8.5 — OpenVINO (CPU + GPU + NPU)** | **Complete** | `openvino-2026.5.1` + `openvino-genai-2026.5.1.0` + `dev-libs/intel-compute-runtime` verified across `['CPU', 'GPU', 'NPU']` (Snapshot `#15`) |
| **Phase 9 — Hardware, `xe` iGPU & SELinux `Enforcing`** | **Complete** | Arc 140T switched to `xe` (Snapshot `#16`); `digikam-9.2.0::local` + `gwenview` installed; `auditd` + GRUB backlog set to `8192`; `local_yoga` v1.6, `local_kauth` v1.1, and `allow_execmem=on` active; booting cleanly in **`SELINUX=enforcing`** with `0` failed units and Snapper baseline `#40` |
| **Phase 10.1 — Git Config Backups** | **Complete** | `local_yoga.te`, `local_kauth.te`, `/etc/default/grub`, `/etc/selinux/config`, `/etc/audit/rules.d/90-backlog.rules`, `grub-btrfsd` drop-in, and `digikam-9.2.0.ebuild` backed up to `gentoo-mjc` |
| **Phase 10.2–10.3 — Next-Gen Terminals** | **Pending** | Build Kwi (v0.3.0) and Kudari (v1.2.0) from source |

## Phase 1: Boot LiveGUI USB, Network & Stage A Git Sync

### 1.1 Boot in UEFI Mode

1. Insert the Gentoo LiveGUI USB, press `F12` at the Lenovo splash screen, and select the **UEFI USB** entry.
2. Open **Konsole** and elevate to root:

```bash
sudo -i
```

**Verify:** `ls /sys/firmware/efi/efivars` lists EFI variables (confirms UEFI boot).

### 1.2 Network & System Clock

1. Connect to Wi-Fi via the KDE taskbar NetworkManager applet or run `nmtui`.
2. Sync the clock so HTTPS and GPG verification succeed:

```bash
chronyd -q
```

**Verify:**

```bash
ip route
ping -c 3 1.1.1.1
curl -sI https://gentoo.org | head -n 1
date -u
```

### 1.3 Stage A: Early Git & GitHub Synchronisation (LiveGUI Host)

> **Tip:** You can automate Steps 1.2–1.3 by running the companion `scripts/livegui-bootstrap.sh` script from your backup USB stick.

Generate the machine's Ed25519 SSH key in RAM now so you can pull configs/scripts immediately and carry the same key into the chroot and final user account.

```bash
mkdir -p ~/.ssh && chmod 700 ~/.ssh
ssh-keygen -t ed25519 -C "yoga-gentoo@mr.mjcummins@gmail.com" -f ~/.ssh/id_ed25519
cat ~/.ssh/id_ed25519.pub
```

1. Open Firefox in LiveGUI, go to **GitHub → Settings → SSH and GPG keys → New SSH key**, and paste the public key.
2. Configure Git and clone your repositories into `/tmp/src`:

```bash
git config --global user.name "MickCummins"
git config --global user.email "mr.mjcummins@gmail.com"

mkdir -p /tmp/src/github.com/MickCummins
cd /tmp/src/github.com/MickCummins
git clone git@github.com:MickCummins/gentoo-mjc.git
git clone git@github.com:MickCummins/scripts.git
```

**Verify:** `ssh -T git@github.com` returns `Hi MickCummins! You've successfully authenticated`, and `ls /tmp/src/github.com/MickCummins/gentoo-mjc` shows your repository.

## Phase 2: Partitioning & Btrfs Subvolumes

> **WARNING:** Confirm which NVMe drive holds Windows 11 and Kubuntu before running `fdisk` or `mkfs`. Running `g` in `fdisk` wipes the entire partition table on the target disk.

### 2.1 Identify the Secondary NVMe Drive

```bash
lsblk -o NAME,SIZE,MODEL,FSTYPE,PARTTYPENAME,MOUNTPOINT
export DISK="/dev/nvme1n1" # Adjust if your secondary NVMe differs
```

**Verify:** `echo "$DISK"` matches the blank/secondary NVMe with no Windows (`ntfs`) or Kubuntu partitions.

### 2.2 Create the GPT Partition Table (`fdisk "$DISK"`)

Run `fdisk "$DISK"` and enter the following sequence:

* `g` — create a new GPT disklabel
* `n` → `1` → default start (`2048`) → `+1G` → `t` → `1` (`EFI System`)
* `n` → `2` → default start → `+64G` → `t` → `2` → `19` (`Linux swap` — 64 GiB for 32 GiB RAM with hibernation headroom)
* `n` → `3` → default start → default end → `t` → `3` → `23` (`Linux root (x86-64)`)
* `w` — write and exit

**Verify:** `fdisk -l "$DISK"` displays 3 partitions: 1 GiB EFI System, 64 GiB Linux swap, and remaining space Linux root (x86-64).

### 2.3 Format Partitions & Activate Swap

```bash
mkfs.vfat -F 32 -n GENTOO_EFI "${DISK}p1"
mkswap -L GENTOO_SWAP "${DISK}p2" && swapon "${DISK}p2"
mkfs.btrfs -L GENTOO_ROOT "${DISK}p3"
```

**Verify:** `swapon --show` and `blkid "${DISK}"p*` show `vfat`, `swap`, and `btrfs` with labels.

### 2.4 Create & Mount Btrfs Subvolumes

```bash
mkdir -p /mnt/gentoo
mount "${DISK}p3" /mnt/gentoo

btrfs subvolume create /mnt/gentoo/@
btrfs subvolume create /mnt/gentoo/@home
btrfs subvolume create /mnt/gentoo/@var_log
btrfs subvolume create /mnt/gentoo/@var_tmp
btrfs subvolume create /mnt/gentoo/@snapshots

umount /mnt/gentoo

BTRFS_OPTS="noatime,compress=zstd:1,space_cache=v2"
mount -o "${BTRFS_OPTS},subvol=@" "${DISK}p3" /mnt/gentoo
mkdir -p /mnt/gentoo/{efi,home,var/log,var/tmp,.snapshots}

mount -o "${BTRFS_OPTS},subvol=@home" "${DISK}p3" /mnt/gentoo/home
mount -o "${BTRFS_OPTS},subvol=@var_log" "${DISK}p3" /mnt/gentoo/var/log
mount -o "${BTRFS_OPTS},subvol=@var_tmp" "${DISK}p3" /mnt/gentoo/var/tmp
mount -o "${BTRFS_OPTS},subvol=@snapshots" "${DISK}p3" /mnt/gentoo/.snapshots

chmod 1777 /mnt/gentoo/var/tmp

# Disable CoW on the disk-backed Portage fallback directory (for huge packages)
mkdir -p /mnt/gentoo/var/tmp/notmpfs
chattr +C /mnt/gentoo/var/tmp/notmpfs
```

**Verify:** `findmnt -R /mnt/gentoo` shows all 5 subvolumes mounted with `compress=zstd:1` and `noatime`; `lsattr -d /mnt/gentoo/var/tmp/notmpfs` shows the `C` (No_COW) attribute.

## Phase 3: Stage3 Extraction, Chroot, Stage B Git Sync & Local Profile

### 3.1 Download, Verify & Extract `stage3-amd64-desktop-systemd`

Copy the latest **Desktop profile | systemd** stage3 `.tar.xz` and `.asc` URLs from `https://www.gentoo.org/downloads/` in Firefox:

```bash
cd /mnt/gentoo
wget "<STAGE3_URL>" "<STAGE3_URL>.asc"
gpg --import /usr/share/openpgp-keys/gentoo-release.asc
gpg --verify stage3-amd64-desktop-systemd-*.tar.xz.asc stage3-amd64-desktop-systemd-*.tar.xz
```

**Verify:** Output contains `Good signature from "Gentoo Linux Release Engineering..."`.

Extract with extended attributes preserved (mandatory for SELinux):

```bash
tar xpvf stage3-amd64-desktop-systemd-*.tar.xz --xattrs-include='*.*' --numeric-owner -C /mnt/gentoo
```

### 3.2 Stage B: Copy SSH Key & Repos into Target, Then Chroot

Run on the LiveGUI host before entering the chroot (or run `scripts/livegui-bootstrap.sh --stage-chroot`):

```bash
mkdir -p /mnt/gentoo/root/.ssh /mnt/gentoo/root/src/github.com/MickCummins
chmod 700 /mnt/gentoo/root/.ssh
cp -a ~/.ssh/id_ed25519* /mnt/gentoo/root/.ssh/
cp -a /tmp/src/github.com/MickCummins/* /mnt/gentoo/root/src/github.com/MickCummins/

cp --dereference /etc/resolv.conf /mnt/gentoo/etc/
arch-chroot /mnt/gentoo
export PS1="(chroot) ${PS1}"
mount /dev/nvme1n1p1 /efi
```

**Verify:** `findmnt /efi` shows your FAT32 ESP mounted, and `ls -la /root/.ssh` shows your `600`-permission private key.

### 3.3 Sync Portage & Install Git / Git-LFS

```bash
emerge-webrsync
eselect news read

emerge --ask --oneshot dev-vcs/git dev-vcs/git-lfs
git lfs install --system
git config --global user.name "MickCummins"
git config --global user.email "mr.mjcummins@gmail.com"
```

**Verify:** `git -C /root/src/github.com/MickCummins/gentoo-mjc pull --ff-only` succeeds cleanly.

### 3.4 Create Local Overlay & Combined Hardened + SELinux + Plasma + systemd Profile

```bash
mkdir -p /var/db/repos/local/{metadata,profiles/hardened-selinux-plasma-systemd}
echo "local" > /var/db/repos/local/profiles/repo_name

cat << 'EOF' > /var/db/repos/local/metadata/layout.conf
masters = gentoo
auto-sync = false
EOF

cat << 'EOF' > /var/db/repos/local/profiles/profiles.desc
amd64 hardened-selinux-plasma-systemd stable
EOF

cat << 'EOF' > /var/db/repos/local/profiles/hardened-selinux-plasma-systemd/parent
gentoo:default/linux/amd64/23.0/desktop/plasma/systemd
gentoo:default/linux/amd64/23.0/hardened/selinux/systemd
EOF

mkdir -p /etc/portage/repos.conf
cat << 'EOF' > /etc/portage/repos.conf/local.conf
[local]
location = /var/db/repos/local
masters = gentoo
auto-sync = no
EOF

eselect profile set local:hardened-selinux-plasma-systemd
```

**Verify:** `emerge --info | grep -E "Profile|USE=" | head -n 5` shows `local:hardened-selinux-plasma-systemd` with `selinux`, `hardened`, `systemd`, `kde`, and `qt6`.

## Phase 4: Hardware-Optimised Toolchain (Clang + `lld` + ThinLTO) & Portage

### 4.1 Bootstrap Clang, `lld` & `cpuid2cpuflags`

```bash
emerge --ask --oneshot llvm-core/clang llvm-core/lld app-portage/cpuid2cpuflags
```

**Verify:** `clang --version` and `ld.lld --version` both return version output.

### 4.2 Hardware USE Flags, Package Overrides & Licenses

```bash
mkdir -p /etc/portage/{package.use,package.env,env,package.license}

echo "*/* $(cpuid2cpuflags)" > /etc/portage/package.use/00cpu-flags

cat << 'EOF' > /etc/portage/package.use/00video_cards
*/* VIDEO_CARDS: -* intel nvidia
EOF

cat << 'EOF' > /etc/portage/package.use/hardware
x11-drivers/nvidia-drivers kernel-open dist-kernel modules-sign
sys-kernel/installkernel grub dracut
sys-boot/grub secureboot
EOF

# Required so NetworkManager/wpa_supplicant does not silently hide WPA1/WPA2 mixed-mode routers (e.g. Huawei)
cat << 'EOF' > /etc/portage/package.use/wifi
net-wireless/wpa_supplicant tkip
EOF

# Expose PipeWire as the system sound server and ALSA backend
cat << 'EOF' > /etc/portage/package.use/pipewire
media-video/pipewire sound-server pipewire-alsa
EOF

# Optional: disable KDE Discover if managing apps via Portage + Flatpak
# Add `pulseaudio` here (or emerge kde-plasma/plasma-pa) if the Plasma taskbar volume widget is missing
cat << 'EOF' > /etc/portage/package.use/plasma
kde-plasma/plasma-meta -discover
EOF

# Trim heavy PIM/panorama dependencies from digiKam
cat << 'EOF' > /etc/portage/package.use/digikam
media-gfx/digikam -addressbook -calendar -panorama
EOF

cat << 'EOF' > /etc/portage/package.license/hardware
sys-kernel/linux-firmware linux-fw-redistributable
sys-firmware/intel-microcode intel-ucode
x11-drivers/nvidia-drivers NVIDIA-r2
EOF
```

### 4.3 Compiler & Build-Directory Escape Hatches

```bash
cat << 'EOF' > /etc/portage/env/gcc.conf
CC="gcc"
CXX="g++"
AR="gcc-ar"
NM="gcc-nm"
RANLIB="gcc-ranlib"
CFLAGS="-march=native -O2 -pipe"
CXXFLAGS="${CFLAGS}"
LDFLAGS="-Wl,-O1 -Wl,--as-needed"
EOF

cat << 'EOF' > /etc/portage/env/no-lto.conf
CFLAGS="${CFLAGS} -fno-lto"
CXXFLAGS="${CXXFLAGS} -fno-lto"
EOF

cat << 'EOF' > /etc/portage/env/llvm-kernel.conf
LLVM="1"
LLVM_IAS="1"
EOF

cat << 'EOF' > /etc/portage/env/notmpfs.conf
PORTAGE_TMPDIR="/var/tmp/notmpfs"
EOF

cat << 'EOF' > /etc/portage/package.env
sys-libs/glibc gcc.conf
sys-devel/gcc gcc.conf
dev-libs/elfutils gcc.conf
sys-boot/grub gcc.conf
sys-kernel/gentoo-kernel llvm-kernel.conf
x11-drivers/nvidia-drivers llvm-kernel.conf
llvm-core/llvm notmpfs.conf
llvm-core/clang notmpfs.conf
dev-lang/rust notmpfs.conf
dev-qt/qtwebengine notmpfs.conf
www-client/firefox notmpfs.conf
media-libs/opencv notmpfs.conf
net-libs/nodejs notmpfs.conf
media-gfx/digikam notmpfs.conf
EOF
```

### 4.4 Write `/etc/portage/make.conf`

```bash
cat << 'EOF' > /etc/portage/make.conf
# Toolchain: Global Clang + lld + ThinLTO on standard glibc/libstdc++
CC="clang"
CXX="clang++"
AR="llvm-ar"
NM="llvm-nm"
RANLIB="llvm-ranlib"

COMMON_FLAGS="-march=native -O2 -pipe -flto=thin"
CFLAGS="${COMMON_FLAGS}"
CXXFLAGS="${COMMON_FLAGS}"
FCFLAGS="-march=native -O2 -pipe"
FFLAGS="${FCFLAGS}"
LDFLAGS="-fuse-ld=lld -Wl,--as-needed"
RUSTFLAGS="${RUSTFLAGS} -C target-cpu=native"

# 16 cores / 32 GiB RAM
MAKEOPTS="-j16 -l16"
PORTAGE_NICENESS="10"
EMERGE_DEFAULT_OPTS="--ask --verbose --with-bdeps=y"

# Portage Elog
PORTAGE_ELOG_CLASSES="warn error log qa"
PORTAGE_ELOG_SYSTEM="save_summary"

# Branch & Licenses
ACCEPT_KEYWORDS="~amd64"
ACCEPT_LICENSE="-* @FREE @BINARY-REDISTRIBUTABLE"

# Pure Wayland KDE Plasma + systemd + SELinux + Dist-Kernel + Secure Boot
USE="wayland vulkan vaapi pipewire screencast networkmanager bluetooth dist-kernel modules-sign secureboot -X"
POLICY_TYPES="targeted"
GRUB_PLATFORMS="efi-64"
L10N="en-GB en"

# Secure Boot & Kernel Module Signing Keys
MODULES_SIGN_KEY="/etc/secureboot/kernel_key.pem"
MODULES_SIGN_CERT="/etc/secureboot/kernel_key.pem"
MODULES_SIGN_HASH="sha512"
SECUREBOOT_SIGN_KEY="/etc/secureboot/kernel_key.pem"
SECUREBOOT_SIGN_CERT="/etc/secureboot/kernel_key.pem"
EOF
```

**Verify:** `emerge --info | grep -E "CC=|CFLAGS=|LDFLAGS=|POLICY_TYPES="` parses cleanly.

### 4.5 Rebuild `@world`, Set Timezone & Locale

```bash
emerge --update --deep --newuse @world
emerge --depclean

ln -sf ../usr/share/zoneinfo/Australia/Brisbane /etc/localtime
echo "en_AU.UTF-8 UTF-8" > /etc/locale.gen
locale-gen
eselect locale set en_AU.UTF-8
env-update && source /etc/profile && export PS1="(chroot) ${PS1}"
```

## Phase 5: Firmware, Signing Keys & Arrow Lake + SELinux Kernel

### 5.1 Install Firmware & Intel Microcode

```bash
emerge sys-kernel/linux-firmware sys-firmware/sof-firmware sys-firmware/intel-microcode
```

**Verify:** `ls /lib/firmware/intel/vpu/vpu_*` confirms Arrow Lake NPU firmware blobs are present.

### 5.2 Generate Unified Secure Boot & Kernel Module Signing Key

```bash
mkdir -p /etc/secureboot && chmod 700 /etc/secureboot
openssl req -new -noenc -utf8 -sha256 -x509 -days 3650 \
 -subj "/CN=YogaPro9i Gentoo SecureBoot/" \
 -outform PEM -out /etc/secureboot/kernel_key.pem \
 -keyout /etc/secureboot/kernel_key.pem
chmod 400 /etc/secureboot/kernel_key.pem
openssl x509 -in /etc/secureboot/kernel_key.pem -inform PEM \
 -out /etc/secureboot/kernel_key.der -outform DER
```

**Verify:** `ls -l /etc/secureboot/kernel_key.pem` shows `-r-------- root root`.

### 5.3 Kernel Config Overrides (SELinux, Arrow Lake, Btrfs, Secure Boot)

> **WARNING:** If you enable `CONFIG_LTO_CLANG_THIN=y`, explicitly keep `CONFIG_CFI_CLANG=n`—kernel CFI frequently panics when loading out-of-tree `nvidia-open` modules.

```bash
mkdir -p /etc/kernel/config.d
cat << 'EOF' > /etc/kernel/config.d/99-yoga-pro-9i.config
# SELinux & Audit
CONFIG_AUDIT=y
CONFIG_SECURITY_SELINUX=y
CONFIG_SECURITY_SELINUX_BOOTPARAM=y
CONFIG_BTRFS_FS_SECURITY=y
CONFIG_EXT4_FS_SECURITY=y
CONFIG_TMPFS_XATTR=y
CONFIG_LSM="lockdown,yama,integrity,selinux,bpf"

# Arrow Lake Graphics (Arc 140T) & NPU
CONFIG_DRM_XE=m
CONFIG_DRM_ACCEL=y
CONFIG_DRM_ACCEL_IVPU=m

# Secure Boot Lockdown & Module Signing
CONFIG_MODULE_SIG=y
CONFIG_MODULE_SIG_FORCE=y
CONFIG_MODULE_SIG_ALL=y
CONFIG_MODULE_SIG_SHA512=y
CONFIG_SECURITY_LOCKDOWN_LSM=y
CONFIG_SECURITY_LOCKDOWN_LSM_EARLY=y
CONFIG_LOCK_DOWN_KERNEL_FORCE_INTEGRITY=y

# Keep kCFI disabled for out-of-tree NVIDIA open modules
# CONFIG_CFI_CLANG is not set
EOF
```

### 5.4 Install `installkernel` & Build `gentoo-kernel`

```bash
emerge sys-kernel/installkernel sys-kernel/gentoo-kernel
```

**Verify:** `/boot` contains `kernel-*` (or `vmlinuz-*`) and `initramfs-*.img`, and `grep -E "DRM_ACCEL_IVPU|DRM_XE|SECURITY_SELINUX" /usr/src/linux/.config` confirms your options merged.

## Phase 6: System Config, Platform Daemons, Snapper & Secure Boot GRUB

### 6.1 Create `/etc/fstab`

Retrieve your exact UUIDs:

```bash
blkid /dev/nvme1n1p1 /dev/nvme1n1p2 /dev/nvme1n1p3
```

Write `/etc/fstab` (do **not** use `discard`; `fstrim.timer` handles NVMe TRIM):

```text
UUID=<EFI_UUID> /efi vfat umask=0077,tz=UTC 0 2
UUID=<SWAP_UUID> none swap sw 0 0
UUID=<ROOT_UUID> / btrfs noatime,compress=zstd:1,space_cache=v2,subvol=@ 0 0
UUID=<ROOT_UUID> /home btrfs noatime,compress=zstd:1,space_cache=v2,subvol=@home 0 0
UUID=<ROOT_UUID> /var/log btrfs noatime,compress=zstd:1,space_cache=v2,subvol=@var_log 0 0
UUID=<ROOT_UUID> /var/tmp btrfs noatime,compress=zstd:1,space_cache=v2,subvol=@var_tmp 0 0
UUID=<ROOT_UUID> /.snapshots btrfs noatime,compress=zstd:1,space_cache=v2,subvol=@snapshots 0 0
tmpfs /var/tmp/portage tmpfs size=16G,uid=portage,gid=portage,mode=775,nosuid,noatime,nodev 0 0
```

**Verify:** `findmnt --verify --verbose` reports zero errors.

### 6.2 Initialise systemd, Hostname, Memory Tuning & Root Password

```bash
systemd-machine-id-setup
systemd-firstboot --prompt
systemctl preset-all --preset-mode=enable-only
echo "yoga-gentoo" > /etc/hostname

cat << 'EOF' > /etc/hosts
127.0.0.1 yoga-gentoo.localdomain yoga-gentoo localhost
::1 yoga-gentoo.localdomain yoga-gentoo localhost
EOF

mkdir -p /etc/tmpfiles.d
cat << 'EOF' > /etc/tmpfiles.d/99-memory-tuning.conf
w /sys/kernel/mm/transparent_hugepage/enabled - - - - madvise
w /sys/kernel/mm/lru_gen/enabled - - - - y
EOF

passwd
```

### 6.3 Install Core Utilities, Arrow Lake Platform Daemons & Snapper

```bash
emerge sys-fs/btrfs-progs sys-fs/dosfstools sys-block/io-scheduler-udev-rules \
 net-misc/networkmanager net-misc/chrony net-wireless/wireless-regdb net-wireless/iw \
 app-shells/bash-completion app-portage/gentoolkit app-admin/sudo \
 sys-power/thermald sys-power/power-profiles-daemon \
 media-libs/libva-intel-media-driver media-libs/vpl-gpu-rt \
 media-libs/alsa-ucm-conf media-sound/alsa-utils sys-apps/bolt sys-apps/fwupd \
 app-backup/snapper app-backup/btrfs-assistant app-backup/grub-btrfs

systemctl enable NetworkManager chronyd fstrim.timer thermald power-profiles-daemon
```

### 6.4 Install GRUB with Shim & MOK Secure Boot

```bash
emerge sys-boot/grub sys-boot/shim sys-boot/mokutil sys-boot/efibootmgr

mkdir -p /efi/EFI/Gentoo
cp /usr/share/shim/BOOTX64.EFI /efi/EFI/Gentoo/shimx64.efi
cp /usr/share/shim/mmx64.efi /efi/EFI/Gentoo/mmx64.efi
cp /usr/lib/grub/grub-x86_64.efi.signed /efi/EFI/Gentoo/grubx64.efi

mokutil --import /etc/secureboot/kernel_key.der
```

Set a temporary one-time password for MokManager when prompted, then register the UEFI entry on `/dev/nvme1n1` partition `1`:

```bash
efibootmgr --create --disk /dev/nvme1n1 --part 1 \
 --loader '\EFI\Gentoo\shimx64.efi' \
 --label 'Gentoo (Secure Boot)' --unicode

echo 'GRUB_CFG=/efi/EFI/Gentoo/grub.cfg' > /etc/env.d/99grub
env-update
```

Edit `/etc/default/grub` and set:

```bash
GRUB_CMDLINE_LINUX="lsm=lockdown,yama,integrity,selinux intel_pstate=active preempt=full nvidia-drm.modeset=1 i915.force_probe=!7d51 xe.force_probe=7d51 audit_backlog_limit=8192"
```

*(Note: `os-prober` is intentionally omitted—UEFI NVRAM `EFI BootNext` entries already expose Windows Boot Manager and Kubuntu without forcing `bootloader_t` to mount foreign partitions under SELinux.)*

Generate the GRUB config:

```bash
grub-mkconfig -o /efi/EFI/Gentoo/grub.cfg
```

**Verify:** `grub-mkconfig` finds both the kernel and initramfs; `efibootmgr -v` lists `Gentoo (Secure Boot)`.

## Phase 7: SELinux Policy, Hybrid GPU Drivers & Pure Wayland KDE Plasma

> **WARNING:** Never set `SELINUX=enforcing` before the first boot, full Btrfs relabelling, and loading your local SELinux policy modules. Enforcing mode on unlabelled files will block `systemd` from booting.

### 7.1 Install SELinux Policy, Desktop Modules & Audit Tools

```bash
emerge sec-policy/selinux-base sec-policy/selinux-base-policy \
 sys-apps/policycoreutils sys-apps/audit app-admin/setools \
 sec-policy/selinux-networkmanager sec-policy/selinux-bluetooth \
 sec-policy/selinux-dbus sec-policy/selinux-sudo

# Increase auditd backlog limit to 8192 to prevent stalls during heavy Portage builds
mkdir -p /etc/audit/rules.d
echo "-b 8192" > /etc/audit/rules.d/90-backlog.rules

systemctl enable auditd
```

Confirm `/etc/selinux/config` starts with `SELINUX=permissive` and `SELINUXTYPE=targeted`.

### 7.2 Install NVIDIA Open Kernel Modules & RTD3 Power Management

```bash
emerge x11-drivers/nvidia-drivers

cat << 'EOF' > /etc/modprobe.d/nvidia.conf
options nvidia NVreg_DynamicPowerManagement=0x02 NVreg_PreserveVideoMemoryAllocations=1 NVreg_TemporaryFilePath=/var/tmp
options nvidia-drm modeset=1 fbdev=1
EOF

cat << 'EOF' > /etc/udev/rules.d/80-nvidia-pm.rules
ACTION=="bind", SUBSYSTEM=="pci", ATTR{vendor}=="0x10de", ATTR{class}=="0x03[0-9]*", TEST=="power/control", ATTR{power/control}="auto"
ACTION=="bind", SUBSYSTEM=="pci", ATTR{vendor}=="0x10de", ATTR{class}=="0x040300", TEST=="power/control", ATTR{power/control}="auto"
EOF

systemctl enable nvidia-suspend nvidia-hibernate nvidia-resume
```

**Verify:** `modinfo nvidia | grep -E "filename|signer"` confirms the module is signed with your key.

### 7.3 Install Pure Wayland KDE Plasma 6 & KWallet SSH Integration

```bash
emerge kde-plasma/plasma-meta kde-plasma/plasma-login-manager \
 kde-plasma/kwallet-pam kde-misc/ksshaskpass kde-plasma/flatpak-kcm \
 kde-apps/konsole kde-apps/dolphin kde-apps/kate kde-apps/gwenview \
 media-video/pipewire media-video/wireplumber \
 sys-apps/flatpak media-fonts/noto media-fonts/noto-emoji

systemctl enable plasmalogin bluetooth
```

### 7.4 Create Daily User & Stage C Git Handoff

```bash
useradd -m -G users,wheel,audio,video,render -s /bin/bash michael
passwd michael

# Move SSH key and Git repos to daily user
mkdir -p /home/michael/{.ssh,src/github.com/MickCummins}
mv /root/.ssh/id_ed25519* /home/michael/.ssh/
mv /root/src/github.com/MickCummins/* /home/michael/src/github.com/MickCummins/
chown -R michael:michael /home/michael/.ssh /home/michael/src
chmod 700 /home/michael/.ssh && chmod 600 /home/michael/.ssh/id_ed25519
```

Run `visudo` and uncomment `%wheel ALL=(ALL:ALL) ALL`.

*(Note: Files moved out of `/root` retain `default_t` / root contexts until relabelled—Phase 8.3 restores proper SELinux contexts via `restorecon` and sets the daily user's Git identity.)*

## Phase 8: First Boot, MOK Enrolment, SELinux Relabel, Desktop Services, Intel NPU & OpenVINO

### 8.1 Unmount & Reboot

```bash
exit
cd /
umount -R /mnt/gentoo
reboot
```

Remove the LiveGUI USB. When **MokManager** appears: select **Enroll MOK → Continue → Yes**, enter your one-time `mokutil` password, and reboot into Gentoo.

### 8.2 Relabel Btrfs for SELinux & Wire Snapper + `grub-btrfsd`

Log in as `michael`:

```bash
sudo sestatus
sudo rlpkg -a -r
sudo reboot
```

After rebooting, label the Btrfs top-level `subvolid=5` root inode (which is not mounted during `rlpkg`), wire Snapper to `@snapshots`, and configure `grub-btrfsd`:

```bash
# Label top-level Btrfs root so grub-btrfs never hits unlabeled_t under Enforcing
sudo mount -o subvolid=5 /dev/nvme1n1p3 /mnt \
  && sudo chcon system_u:object_r:root_t /mnt \
  && sudo umount /mnt

sudo umount /.snapshots && sudo rmdir /.snapshots
sudo snapper -c root create-config /
sudo btrfs subvolume delete /.snapshots
sudo mkdir /.snapshots && sudo mount -a
sudo chmod 750 /.snapshots

# Use /mnt as TMPDIR for grub-btrfsd daemon
sudo mkdir -p /etc/systemd/system/grub-btrfsd.service.d
sudo tee /etc/systemd/system/grub-btrfsd.service.d/tmpdir.conf << 'EOF'
[Service]
Environment="TMPDIR=/mnt"
EOF

sudo systemctl daemon-reload
sudo systemctl enable --now snapper-timeline.timer snapper-cleanup.timer grub-btrfsd.service
```

**Verify:** `sestatus` shows `enabled`, `ls -Z /` shows valid `system_u:object_r:*` labels, and `sudo snapper -c root list` shows snapshot `#0`.

### 8.3 Wire KWallet + `ssh-agent`, PipeWire Audio & Wi-Fi Notes

1. Ensure `/etc/pam.d/plasmalogin` includes:

```text
auth optional pam_kwallet5.so
session optional pam_kwallet5.so auto_start
```

2. Restore SELinux contexts on moved user files, configure daily-user Git identity, and enable the user `ssh-agent` socket:

```bash
sudo restorecon -Rv ~/.ssh ~/src
git config --global user.name "MickCummins"
git config --global user.email "mr.mjcummins@gmail.com"

systemctl --user enable --now ssh-agent.socket
mkdir -p ~/.config/environment.d
cat << 'EOF' > ~/.config/environment.d/10-ssh-askpass.conf
SSH_ASKPASS=/usr/bin/ksshaskpass
SSH_ASKPASS_REQUIRE=prefer
EOF
```

3. Enable and start PipeWire and WirePlumber user services:

```bash
systemctl --user enable --now pipewire.socket pipewire-pulse.socket wireplumber.service
systemctl --user is-active pipewire pipewire-pulse wireplumber
wpctl status
```

**Verify:** All three units return `active`, and `wpctl status` lists `Core Ultra 200H/200V Series Processors HD Audio Speaker` as the default sink and `Digital Microphone` as the default source.

4. **Intel Wi-Fi 7 BE201 (`iwlmld`) Note:** The BE201 uses a self-managed regulatory domain and ignores `iw reg set` / `cfg80211.ieee80211_regdom`. If WPA1/WPA2 mixed-mode APs appear in `sudo iw dev wlp0s20f3 scan` but are hidden from `nmcli device wifi list`, verify `net-wireless/wpa_supplicant` is built with `USE="tkip"` (Phase 4.2) and restart `wpa_supplicant` and `NetworkManager`.

### 8.3.1 Standardised Home Layout & Lowercase XDG SELinux Labels

Run `init_home_layout.py` to migrate capitalised XDG directories (`Desktop`, `Downloads`, `Pictures`) to the standardised lowercase layout (`~/desktop`, `~/downloads`, `~/docs`, `~/media/*`, `~/ai/*`), configure Dolphin Places, and map Gentoo SELinux XDG file contexts so confined apps (such as Chrome) can write to them under `Enforcing`:

```bash
python3 ~/src/github.com/MickCummins/scripts/init_home_layout.py

sudo semanage fcontext -a -t xdg_downloads_t "/home/michael/downloads(/.*)?"
sudo semanage fcontext -a -t xdg_documents_t "/home/michael/docs(/.*)?"
sudo semanage fcontext -a -t xdg_pictures_t  "/home/michael/media/pictures(/.*)?"
sudo semanage fcontext -a -t xdg_music_t     "/home/michael/media/music(/.*)?"
sudo semanage fcontext -a -t xdg_videos_t    "/home/michael/media/videos(/.*)?"

sudo restorecon -Rv /home/michael/downloads /home/michael/docs /home/michael/media
ls -Zd /home/michael/downloads
```

*(Note: Update Chrome's download location in `chrome://settings/downloads` to `/home/michael/downloads`, and point digiKam to `/home/michael/media/pictures` if prompted.)*

### 8.4 Intel Arrow Lake NPU Udev Rule & Local Ebuilds (`v1.39.1`, `digikam-9.2.0`)

1. **Create the `/dev/accel/accel0` udev rule:**

```bash
sudo tee /etc/udev/rules.d/70-intel-npu.rules << 'EOF'
SUBSYSTEM=="accel", KERNEL=="accel*", GROUP="render", MODE="0660"
EOF
sudo udevadm control --reload-rules
sudo udevadm trigger --subsystem-match=accel
ls -lZ /dev/accel/accel0
lsmod | grep intel_vpu
```

2. **Stage and emerge `dev-libs/intel-npu-driver-1.39.1` from source:**

```bash
sudo mkdir -p /var/db/repos/local/dev-libs/intel-npu-driver

sudo tee /var/db/repos/local/dev-libs/intel-npu-driver/intel-npu-driver-1.39.1.ebuild << 'EOF'
# Copyright 2026 Gentoo Authors
# Distributed under the terms of the GNU General Public License v2

EAPI=8

inherit cmake git-r3

DESCRIPTION="Intel Neural Processing Unit (NPU) user-mode driver"
HOMEPAGE="https://github.com/intel/linux-npu-driver"
EGIT_REPO_URI="https://github.com/intel/linux-npu-driver.git"
EGIT_COMMIT="v${PV}"

LICENSE="MIT BSD"
SLOT="0"
KEYWORDS="~amd64"
IUSE="validation tools"

DEPEND="
	dev-libs/level-zero:=
"
RDEPEND="${DEPEND}"
BDEPEND="
	virtual/pkgconfig
"

src_prepare() {
	if [[ -f cmake/compiler_flags.cmake ]]; then
		sed -i -E 's/-Werror(=[^" ]+)?//g' cmake/compiler_flags.cmake || die
	fi
	cmake_src_prepare
}

src_configure() {
	local mycmakeargs=(
		-DENABLE_NPU_COMPILER_BUILD=OFF
		-DENABLE_NPU_PERFETTO_BUILD=OFF
		-DENABLE_VALIDATION_BUILD=$(usex validation ON OFF)
		-DENABLE_TOOLS_BUILD=$(usex tools ON OFF)
		-DENABLE_OFFLINE_COMPILATION_SUPPORT=OFF
	)
	cmake_src_configure
}

src_install() {
	cmake_src_install

	# Do not install unexpanded Git LFS firmware stubs over sys-kernel/linux-firmware
	rm -rf "${ED}/lib/firmware" "${ED}/usr/lib/firmware"
}
EOF

sudo ebuild /var/db/repos/local/dev-libs/intel-npu-driver/intel-npu-driver-1.39.1.ebuild manifest
sudo emerge -av dev-libs/intel-npu-driver
```

3. **Stage and emerge `dev-libs/intel-npu-compiler-bin-1.39.1`:**

OpenVINO 2026.5.1 Linux PyPI wheels omit `libopenvino_intel_npu_compiler*.so`. Packaging Intel's matching `v1.39.1` compiler `.deb` installs `/usr/lib64/libopenvino_intel_npu_compiler*.so` with proper Portage tracking and SELinux `lib_t` labels:

```bash
sudo mkdir -p /var/db/repos/local/dev-libs/intel-npu-compiler-bin

sudo tee /var/db/repos/local/dev-libs/intel-npu-compiler-bin/intel-npu-compiler-bin-1.39.1.ebuild << 'EOF'
# Copyright 2026 Gentoo Authors
# Distributed under the terms of the GNU General Public License v2

EAPI=8

inherit multilib unpacker

MY_BUILD="20261119-44517102376"

DESCRIPTION="Prebuilt Intel NPU compiler library for dev-libs/intel-npu-driver"
HOMEPAGE="https://github.com/intel/linux-npu-driver"
SRC_URI="https://github.com/intel/linux-npu-driver/releases/download/v${PV}/linux-npu-driver-v${PV}.${MY_BUILD}-ubuntu2404.tar.gz"
S="${WORKDIR}"

LICENSE="Apache-2.0 MIT"
SLOT="0"
KEYWORDS="~amd64"
RESTRICT="strip"

RDEPEND="
	~dev-libs/intel-npu-driver-${PV}
	dev-cpp/tbb:=
"
BDEPEND="
	app-arch/xz-utils
	app-arch/zstd
"

QA_PREBUILT="usr/lib*/lib*.so*"

src_unpack() {
	default

	local debs=( "${WORKDIR}"/intel-driver-compiler-npu_*.deb )
	[[ ${#debs[@]} -eq 1 && -f ${debs[0]} ]] || die "Could not locate unique intel-driver-compiler-npu .deb"

	mkdir -p "${WORKDIR}/compiler" || die
	pushd "${WORKDIR}/compiler" >/dev/null || die
	unpack_deb "${debs[0]}"
	popd >/dev/null || die
}

src_install() {
	local libdir="${WORKDIR}/compiler/usr/lib/x86_64-linux-gnu"
	[[ -d ${libdir} ]] || libdir="${WORKDIR}/compiler/usr/lib"

	dodir "/usr/$(get_libdir)"
	cp -a "${libdir}"/lib*.so* "${ED}/usr/$(get_libdir)/" || die
	find "${ED}/usr/$(get_libdir)" -type f -name '*.so*' -exec chmod 0755 {} + || die
}
EOF

sudo ebuild /var/db/repos/local/dev-libs/intel-npu-compiler-bin/intel-npu-compiler-bin-1.39.1.ebuild manifest
sudo emerge -av dev-libs/intel-npu-compiler-bin
```

4. **Local `media-gfx/digikam-9.2.0::local` ebuild:** Staged from `gentoo-mjc/hosts/yoga-gentoo/local-overlay/media-gfx/digikam/digikam-9.2.0.ebuild` with obsolete `8.x` Qt5 patches removed for Qt6/KF6 compatibility.

### 8.5 OpenVINO Stack Installation & CPU/GPU/NPU Verification

1. **Install Intel Compute Runtime for Arc 140T GPU inference:**

```bash
sudo emerge -av dev-libs/intel-compute-runtime
```

2. **Create a dedicated Python virtual environment and install OpenVINO:**

```bash
python3 -m venv ~/openvino-env
source ~/openvino-env/bin/activate
pip install --upgrade pip
pip install openvino openvino-genai
```

3. **Verify CPU, Arc 140T GPU, and Arrow Lake NPU detection & compilation:**

```bash
python3 - << 'EOF'
import openvino as ov
import numpy as np

core = ov.Core()
print("Available OpenVINO devices:", core.available_devices)
for dev in core.available_devices:
    print(f"  {dev}: {core.get_property(dev, 'FULL_DEVICE_NAME')}")
print("  NPU compiler version:", core.get_property("NPU", "NPU_COMPILER_VERSION"))

param_a = ov.opset13.parameter([1, 3, 16, 16], np.float16, name="a")
param_b = ov.opset13.parameter([1, 3, 16, 16], np.float16, name="b")
model = ov.Model([ov.opset13.add(param_a, param_b)], [param_a, param_b], "npu_smoke_test")

compiled = core.compile_model(model, "NPU")
res = compiled([np.ones((1, 3, 16, 16), dtype=np.float16),
                np.ones((1, 3, 16, 16), dtype=np.float16)])[0]
assert np.allclose(res, 2.0), "Unexpected NPU output"
print("NPU smoke test PASSED!")
EOF
```

**Verify:** Confirmed passing across `['CPU', 'GPU', 'NPU']` with zero SELinux AVC denials.

## Phase 9: Hardware Verification, SELinux `Enforcing` Transition & Baseline Snapshot

### 9.1 Hardware & Audio Verification

```bash
# Secure Boot & CPU scaling
mokutil --sb-state
cat /sys/devices/system/cpu/intel_pstate/status

# Arc 140T (xe) + VA-API decode
lspci -k | grep -EA3 "VGA|3D"
vainfo | head -n 15

# RTX 5060 idle suspend & PRIME Render Offload
cat /sys/bus/pci/devices/0000:01:00.0/power/runtime_status
__NV_PRIME_RENDER_OFFLOAD=1 __GLX_VENDOR_LIBRARY_NAME=nvidia nvidia-smi

# Audio playback & stage3 cleanup
wpctl set-volume @DEFAULT_AUDIO_SINK@ 0.60
speaker-test -t wav -c 2 -l 1
sudo rm -f /stage3-*.tar.*
```

### 9.2 SELinux `Enforcing` Policy Modules, File Contexts & Booleans

Before switching `/etc/selinux/config` to `SELINUX=enforcing`, apply the custom `fcontext` rules, `allow_execmem` boolean (required by `kwin_wayland` / Qt6 JIT), and local policy modules (`local_kauth` v1.1 and `local_yoga` v1.6 stored in `gentoo-mjc/hosts/yoga-gentoo/selinux/`):

```bash
# Custom file contexts
sudo semanage fcontext -a -t bin_t '/usr/share/plasmalogin/scripts(/.*)?'
sudo semanage fcontext -a -t mesa_shader_cache_t '/home/michael/\.cache/nvidia(/.*)?'
sudo semanage fcontext -a -t kauth_helper_exec_t '/usr/libexec/kf6/kauth(/.*)?'
sudo restorecon -Rv /usr/share/plasmalogin/scripts /home/michael/.cache/nvidia /usr/libexec/kf6/kauth

# Compile & load local_kauth (v1.1) and local_yoga (v1.6)
cd ~/src/github.com/MickCummins/gentoo-mjc/hosts/yoga-gentoo/selinux
for mod in local_kauth local_yoga; do
    checkmodule -M -m -o "${mod}.mod" "${mod}.te"
    semodule_package -o "${mod}.pp" -m "${mod}.mod"
    sudo semodule -i "${mod}.pp"
    rm -f "${mod}.mod" "${mod}.pp"
done

# Enable execmem for Plasma/Qt6 JIT & load audit backlog rules
sudo setsebool -P allow_execmem on
sudo augenrules --load

# Switch to Enforcing and reboot
sudo sed -i 's/^SELINUX=permissive$/SELINUX=enforcing/' /etc/selinux/config
sudo systemctl reboot
```

**Verify after reboot:**

```bash
getenforce && systemctl --failed
ls -Zd /dev/nvidia*
sudo auditctl -s | grep -E 'enabled|backlog_limit|lost'
```

Expected: `Enforcing`, `0 loaded units listed`, `/dev/nvidia*` labeled `xserver_misc_device_t`, `backlog_limit 8192`, `lost 0`.

### 9.2.1 Firewall (UFW), Daemon Cleanup, LLMNR, Sysctl & `/root` Contexts

1. **Enable UFW (`DROP` incoming/routed, `ALLOW` outgoing)** and clear any stale `/run/xtables.lock`:

```bash
sudo emerge -av net-firewall/ufw
sudo rm -f /run/xtables.lock
sudo systemctl enable --now ufw.service
sudo ufw status verbose
```

2. **Disable conflicting time & network daemons** (`chronyd` and `NetworkManager` are authoritative):

```bash
sudo systemctl disable --now systemd-timesyncd.service systemd-networkd.service systemd-networkd-wait-online.service
```

3. **Disable LLMNR in `systemd-resolved`** to close UDP/TCP port `5355`:

```bash
sudo mkdir -p /etc/systemd/resolved.conf.d
sudo tee /etc/systemd/resolved.conf.d/10-hardening.conf << 'EOF_RES'
[Resolve]
LLMNR=no
EOF_RES
sudo systemctl restart systemd-resolved
```

4. **Apply desktop kernel & network `sysctl` hardening:**

```bash
sudo mkdir -p /etc/sysctl.d
sudo tee /etc/sysctl.d/99-hardening.conf << 'EOF_SYS'
kernel.kptr_restrict = 2
kernel.sysrq = 16
net.core.bpf_jit_harden = 2
net.ipv4.tcp_rfc1337 = 1
net.ipv4.conf.all.send_redirects = 0
net.ipv6.conf.all.use_tempaddr = 2
net.ipv6.conf.default.use_tempaddr = 2
EOF_SYS
sudo sysctl --system
```

5. **Label `/root` cleanly under Gentoo's targeted policy** (replaces fallback `default_t`):

```bash
sudo semanage fcontext -a -f d -t user_home_dir_t "/root"
sudo semanage fcontext -a -t user_home_t "/root/.+"
sudo semanage fcontext -a -t xdg_cache_t "/root/\.cache(/.*)?"
sudo restorecon -Rv /root
```

**Verify:** Run `sudo python3 ~/src/github.com/MickCummins/scripts/gentoo_security_audit.py` and confirm `ufw.service` is `active`, `-LLMNR` is set in `resolvectl`, `99-hardening.conf` values are live, and `glsa-check` reports zero affected advisories.

### 9.3 Lock In Clean `Enforcing` Btrfs Snapshot

```bash
sudo snapper -c root create --type single --cleanup-algorithm number \
  --description "SELinux Enforcing clean baseline (local_yoga v1.4, digikam-9.2.0)"
sudo grub-mkconfig -o /efi/EFI/Gentoo/grub.cfg
```

## Phase 10: Post-Build Backups & Next-Gen Terminals

### 10.1 Back Up Local Overlay & System Configs to `gentoo-mjc` (Complete)

Tracked under `~/src/github.com/MickCummins/gentoo-mjc/hosts/yoga-gentoo/`:
* `selinux/local_yoga.te` (v1.6) & `selinux/local_kauth.te` (v1.1)
* `etc/default/grub`, `etc/selinux/config`, `etc/audit/rules.d/90-backlog.rules`, `etc/systemd/system/grub-btrfsd.service.d/tmpdir.conf`, `etc/sysctl.d/99-hardening.conf`, `etc/systemd/resolved.conf.d/10-hardening.conf`
* `local-overlay/media-gfx/digikam/digikam-9.2.0.ebuild` (plus NPU ebuilds & udev rules)

### 10.2 Build Kwi (v0.3.0) from Source (Pending)

Create a local CMake ebuild under `/var/db/repos/local/kde-apps/kwi/` linking against `dev-libs/libghostty-vt` and `dev-libs/kirigami-app-components` from `::gentoo` (requires CMake 3.28+, Qt 6.11+, KF 6.29+, and Kirigami Addons 1.11+). Keep `kde-apps/konsole` installed as fallback.

### 10.3 Build Kudari (v1.2.0) from Source (Pending)

Build the Rust + QML/Kirigami Wayland drop-down terminal (requires `rustc` 1.100+, CMake, `lld`, Qt 6, KF 6.16+, and `kde-plasma/layer-shell-qt` 6.6+). Run `restorecon` if installed outside Portage, audit `ausearch -m avc` for any layer-shell or D-Bus denials, and keep `kde-apps/konsole` installed as fallback.
## Phase 11: KDE SDK, Accounts & PIM Stacks

- **Pre-snapshot:** `snapper -c root create --description "pre-kde-sdk-pim-stack"`
- **Portage sets:** `/etc/portage/sets/kde-sdk-desktop` (53/53 merged, 26.12.0 / 6.8.4) and `/etc/portage/sets/kde-pim` (49/49 merged, 26.08.3 PIM stack, SQLite default via `akonadi-config-1`)
- **USE overrides:** `/etc/portage/package.use/99-kde-full-stack` (`dev-qt/qttools designer`, `kde-apps/kdesdk-meta` with `git webengine`, `dev-util/kdevelop webengine`, `www-client/falkon handbook`)
- **SELinux modules pulled:** `sec-policy/selinux-kdeconnect`, `sec-policy/selinux-sasl`, `sec-policy/selinux-ldap`
- **Follow-ups:** Verify `QSQLITE` in `~/.config/akonadi/akonadiserverrc` on first PIM launch; review `chromium_t` `unix_stream_socket` AVCs in `hosts/yoga-gentoo/selinux/local_yoga.te`.
