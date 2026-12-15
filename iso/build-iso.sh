#!/usr/bin/env bash
# Builds GoldenOSX-OS UEFI Live + Installable ISO (Debian Trixie + XanMod Linux 7.3+ + cage + KVM + reims-vgpu)
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
ENGINE_TAR="${1:?Usage: build-iso.sh <engine.tar.gz> <out_dir>}"
OUT_DIR="${2:?Usage: build-iso.sh <engine.tar.gz> <out_dir>}"
GITHUB_REPO="${GITHUB_REPOSITORY:-lucasmotasuper6767-create/golden-osx-os}"
VERSION="$(tr -d ' \r\n' < "$REPO_ROOT/VERSION")"

WORK="/tmp/golden-iso-work"
CHROOT="$WORK/chroot"
ISO_ROOT="$WORK/iso"
rm -rf "$WORK"
mkdir -p "$CHROOT" "$ISO_ROOT/live" "$ISO_ROOT/boot/grub" "$OUT_DIR"

export DEBIAN_FRONTEND=noninteractive

echo "=== [1/7] Installing host ISO build tools ==="
apt-get update
apt-get install -y --no-install-recommends \
    debootstrap squashfs-tools xorriso mtools dosfstools \
    grub-efi-amd64-bin grub-common grub2-common ca-certificates curl gnupg

echo "=== [2/7] Bootstrapping minimal Debian Trixie rootfs ==="
debootstrap --arch=amd64 --variant=minbase trixie "$CHROOT" http://deb.debian.org/debian

mount --bind /dev "$CHROOT/dev"
mount --bind /dev/pts "$CHROOT/dev/pts"
mount -t proc proc "$CHROOT/proc"
mount -t sysfs sysfs "$CHROOT/sys"
trap 'umount -lf "$CHROOT/dev/pts" "$CHROOT/dev" "$CHROOT/proc" "$CHROOT/sys" 2>/dev/null || true' EXIT

cat > "$CHROOT/etc/apt/sources.list" << 'EOF'
deb http://deb.debian.org/debian trixie main contrib non-free non-free-firmware
deb http://deb.debian.org/debian-security trixie-security main contrib non-free non-free-firmware
deb http://deb.debian.org/debian trixie-updates main contrib non-free non-free-firmware
deb http://deb.debian.org/debian trixie-backports main contrib non-free non-free-firmware
EOF

echo "=== [3/7] Installing Debian Trixie Wayland/KVM/Vulkan stack + official Linux 7.3+ kernel ==="
chroot "$CHROOT" /bin/bash -euo pipefail -c '
export DEBIAN_FRONTEND=noninteractive

apt-get update
echo "Installing minimal Debian Trixie Wayland/KVM/Vulkan/PipeWire/ThinkPad stack..."
apt-get install -y --no-install-recommends \
    live-boot \
    systemd-sysv initramfs-tools \
    dbus dbus-user-session libpam-systemd seatd polkitd \
    firmware-linux-free firmware-iwlwifi firmware-intel-graphics firmware-misc-nonfree intel-microcode wireless-regdb \
    cage foot xwayland fonts-dejavu-core xkb-data \
    mesa-vulkan-drivers libvulkan1 vulkan-tools libegl1 libgbm1 libgl1 libdrm2 \
    libva2 libva-drm2 intel-media-va-driver i965-va-driver \
    libwayland-client0 libwayland-cursor0 libwayland-egl1 libdecor-0-0 libdecor-0-plugin-1-gtk \
    libx11-6 libxext6 libxrandr2 libxcursor1 libxi6 libxfixes3 libxss1 libxtst6 libxkbcommon0 \
    libglib2.0-0t64 libpixman-1-0 libslirp0 libfdt1 libusb-1.0-0 liburing2 libgnutls30t64 libgtk-3-0t64 \
    pipewire pipewire-pulse wireplumber libpipewire-0.3-0 libpulse0 libasound2t64 alsa-utils \
    network-manager wpasupplicant rfkill \
    ntfs-3g dosfstools e2fsprogs parted gdisk rsync \
    msr-tools zram-tools sudo curl ca-certificates tar xz-utils python3 \
    grub-efi-amd64 grub-efi-amd64-bin efibootmgr \
    ovmf pciutils usbutils iproute2 kmod procps htop nano

# Upgrade Mesa Vulkan/GL/GBM/VA stack to Debian trixie-backports (Mesa 26.1+ — huge Intel ANV Vulkan perf & shader fixes!)
echo "Upgrading Mesa Vulkan/Intel ANV stack to trixie-backports (Mesa 26.1+)..."
apt-get install -y --no-install-recommends -t trixie-backports \
    mesa-vulkan-drivers libgl1-mesa-dri libegl-mesa0 libgbm1 libglx-mesa0 mesa-va-drivers || \
    echo "WARN: Some trixie-backports Mesa packages fell back to Trixie default"
dpkg -l mesa-vulkan-drivers | grep '^ii'

# Pin Debian sid at low priority (100) and install ONLY linux-image-amd64/unstable (Linux 7.3+ >= 7.2)
cat > /etc/apt/sources.list.d/debian-sid-kernel.list << "SID"
deb http://deb.debian.org/debian sid main contrib non-free non-free-firmware
SID

cat > /etc/apt/preferences.d/99-sid-kernel << "PIN"
Package: *
Pin: release a=unstable
Pin-Priority: 100
PIN

apt-get update
echo "Installing official Debian Linux 7.3+ kernel (keeping Trixie userland intact)..."
apt-get install -y --no-install-recommends linux-image-amd64/unstable

# Verify installed kernel is >= 7.2 (required by reims-graphics-pci on Linux!)
KVER=$(ls /lib/modules | sort -V | tail -n1)
echo "Installed kernel: $KVER"
KMAJ=$(echo "$KVER" | cut -d. -f1)
KMNR=$(echo "$KVER" | cut -d. -f2)
if [ "$KMAJ" -lt 7 ] || { [ "$KMAJ" -eq 7 ] && [ "$KMNR" -lt 2 ]; }; then
    echo "ERROR: Kernel $KVER is below Linux 7.2 required by reims-vgpu!" >&2
    exit 1
fi
echo "[OK] Kernel $KVER satisfies Linux >= 7.2!"
'

echo "=== [4/7] Installing GoldenOSX-OS rootfs, engine, user & autologin ==="
cp -a "$REPO_ROOT/rootfs/." "$CHROOT/"
cp -f "$REPO_ROOT/VERSION" "$CHROOT/opt/golden-osx/VERSION"
cat > "$CHROOT/etc/golden-osx/repo.conf" << EOF
GITHUB_REPO="${GITHUB_REPO}"
GITHUB_BRANCH="main"
EOF

mkdir -p "$CHROOT/opt/golden-osx/engine" "$CHROOT/var/lib/golden-osx/vms" "$CHROOT/var/lib/golden-osx/logs"
tar -xzf "$ENGINE_TAR" -C "$CHROOT/opt/golden-osx/engine"

# Ensure ReimsGraphics.rom is ALWAYS present and non-empty inside the ISO!
ROM_DST="$CHROOT/opt/golden-osx/engine/share/reims/ReimsGraphics.rom"
if [ ! -s "$ROM_DST" ]; then
    echo "Fetching prebuilt ReimsGraphics.rom from tqmane/reims-vgpu..."
    mkdir -p "$(dirname "$ROM_DST")"
    curl -fsSL "https://raw.githubusercontent.com/tqmane/reims-vgpu/000f4824e0b0d02b5a286965df8892234c9fb89e/firmware/prebuilt/ReimsGraphics.rom" -o "$ROM_DST"
fi
test -s "$ROM_DST" || { echo "ERROR: ReimsGraphics.rom missing or empty!" >&2; exit 1; }
ls -lh "$ROM_DST"

chroot "$CHROOT" /bin/bash -euo pipefail -c '
echo "golden-osx" > /etc/hostname
cat > /etc/hosts << "HOSTS"
127.0.0.1 localhost
127.0.1.1 golden-osx
HOSTS

# Create passwordless golden user with kvm/video/render/audio/sudo groups
groupadd -f kvm
groupadd -f video
groupadd -f render
groupadd -f audio
groupadd -f input
groupadd -f netdev
groupadd -f plugdev
groupadd -f _seatd
id -u golden >/dev/null 2>&1 || useradd -m -s /bin/bash -G sudo,kvm,video,render,audio,input,netdev,plugdev,_seatd golden
echo "golden:golden" | chpasswd
echo "root:golden" | chpasswd
echo "golden ALL=(ALL) NOPASSWD:ALL" > /etc/sudoers.d/90-golden
chmod 440 /etc/sudoers.d/90-golden
chown -R golden:golden /var/lib/golden-osx

chmod +x /opt/golden-osx/bin/* /opt/golden-osx/sys/*

# Autologin golden on tty1 -> launch cage + foot + golden-tui automatically!
mkdir -p /etc/systemd/system/getty@tty1.service.d
cat > /etc/systemd/system/getty@tty1.service.d/autologin.conf << "AUTO"
[Service]
ExecStart=
ExecStart=-/sbin/agetty --autologin golden --noclear %I $TERM
AUTO

cat > /home/golden/.bash_profile << "PROF"
if [ -z "${WAYLAND_DISPLAY:-}" ] && [ "$(tty)" = "/dev/tty1" ]; then
    exec /opt/golden-osx/bin/golden-session.sh
fi
PROF
chown golden:golden /home/golden/.bash_profile

# Enable core lightweight services
systemctl enable NetworkManager.service
systemctl enable seatd.service || true
systemctl enable golden-tune.service
systemctl enable golden-throttle.service

# Verify ZERO missing shared libraries for QEMU, reims-vgpu-compile, cage, and foot!
for bin in /opt/golden-osx/engine/bin/qemu-system-x86_64 /opt/golden-osx/engine/bin/reims-vgpu-compile /usr/bin/cage /usr/bin/foot; do
    [ -x "$bin" ] || { echo "ERROR: Required binary missing: $bin" >&2; exit 1; }
    if ldd "$bin" | grep -q "not found"; then
        echo "ERROR: Missing shared libraries for $bin:" >&2
        ldd "$bin" | grep "not found" >&2
        exit 1
    fi
done
/opt/golden-osx/engine/bin/qemu-system-x86_64 -device help | grep -q '"reims-graphics-pci"'
test -s /opt/golden-osx/engine/share/reims/ReimsGraphics.rom
echo "[OK] Verified zero missing shared libraries, ReimsGraphics.rom, & reims-graphics-pci works inside chroot!"

# Regenerate initramfs & clean apt caches to keep ISO super compact
update-initramfs -u -k all
apt-get clean
rm -rf /var/lib/apt/lists/* /tmp/* /var/tmp/*
'

echo "=== [5/7] Exporting kernel, initrd, and SquashFS (zstd fast boot) ==="
VMLINUZ=$(ls "$CHROOT"/boot/vmlinuz-* | sort -V | tail -n1)
INITRD=$(ls "$CHROOT"/boot/initrd.img-* | sort -V | tail -n1)
cp -f "$VMLINUZ" "$ISO_ROOT/live/vmlinuz"
cp -f "$INITRD" "$ISO_ROOT/live/initrd.img"

umount -lf "$CHROOT/dev/pts" "$CHROOT/dev" "$CHROOT/proc" "$CHROOT/sys" 2>/dev/null || true
mksquashfs "$CHROOT" "$ISO_ROOT/live/filesystem.squashfs" -comp zstd -Xcompression-level 12 -b 1M -noappend

echo "=== [6/7] Creating UEFI GRUB bootloader (EFIBOOT) ==="
cat > "$ISO_ROOT/boot/grub/grub.cfg" << 'EOF'
insmod all_video
insmod part_gpt
insmod part_msdos
insmod iso9660
insmod fat
insmod search
insmod search_label
insmod search_fs_file
insmod linux

search --no-floppy --set=root --file /live/vmlinuz
if [ ! -f /live/vmlinuz ]; then
    search --no-floppy --set=root --label GOLDENOSX_OS
fi

set default=0
set timeout=3

menuentry "GoldenOSX-OS (Live — Linux 7.3+ KVM + reims-vgpu Vulkan 60 FPS)" {
    linux /live/vmlinuz boot=live quiet intel_iommu=on iommu=pt
    initrd /live/initrd.img
}

menuentry "GoldenOSX-OS (Live — Verbose / Debug)" {
    linux /live/vmlinuz boot=live intel_iommu=on iommu=pt
    initrd /live/initrd.img
}
EOF

EFI_IMG="$WORK/efiboot.img"
dd if=/dev/zero of="$EFI_IMG" bs=1M count=8
mkfs.vfat "$EFI_IMG"
mmd -i "$EFI_IMG" ::/EFI ::/EFI/BOOT
grub-mkstandalone \
    --format=x86_64-efi \
    --output="$WORK/BOOTX64.EFI" \
    --modules="part_gpt part_msdos iso9660 fat ext2 search search_label search_fs_file linux normal configfile all_video" \
    --locales="" --fonts="" \
    "boot/grub/grub.cfg=$ISO_ROOT/boot/grub/grub.cfg"
mcopy -i "$EFI_IMG" "$WORK/BOOTX64.EFI" ::/EFI/BOOT/BOOTX64.EFI
cp -f "$EFI_IMG" "$ISO_ROOT/boot/grub/efiboot.img"

echo "=== [7/7] Building final UEFI bootable ISO ==="
ISO_PATH="$OUT_DIR/GoldenOSX-OS-v${VERSION}-x86_64.iso"
xorriso -as mkisofs \
    -iso-level 3 \
    -full-iso9660-filenames \
    -volid "GOLDENOSX_OS" \
    -eltorito-alt-boot \
    -e boot/grub/efiboot.img \
    -no-emul-boot \
    -isohybrid-gpt-basdat \
    -output "$ISO_PATH" \
    "$ISO_ROOT"

sha256sum "$ISO_PATH" > "${ISO_PATH}.sha256"
ls -lh "$ISO_PATH" "${ISO_PATH}.sha256"
echo "[SUCESSO] ISO pronta em $ISO_PATH!"
