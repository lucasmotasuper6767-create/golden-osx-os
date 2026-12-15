#!/usr/bin/env bash
# Compiles tqmane/reims-vgpu (Vulkan Linux) + qemu-system-x86_64 with reims-graphics-pci
# Runs inside debian:trixie container in GitHub Actions so libs match the GoldenOSX-OS ISO 100%.
set -euo pipefail

OUT_DIR="${1:?Usage: build-engine.sh <out_dir>}"
WORK_DIR="${WORK_DIR:-/tmp/reims-build}"
REPO_URL="https://github.com/tqmane/reims-vgpu.git"
REPO_BRANCH="fix/gg-metal-c9"
REPO_COMMIT="000f4824e0b0d02b5a286965df8892234c9fb89e"

mkdir -p "$OUT_DIR" "$WORK_DIR"
export DEBIAN_FRONTEND=noninteractive

echo "=== [1/5] Installing Debian Trixie build dependencies ==="
apt-get update
apt-get install -y --no-install-recommends \
    build-essential git curl ca-certificates pkg-config python3 python3-venv python3-tomli \
    ninja-build meson flex bison bzip2 cmake binutils clang lld \
    libglib2.0-dev libpixman-1-dev libslirp-dev zlib1g-dev libfdt-dev \
    libpipewire-0.3-dev libpulse-dev libasound2-dev libusb-1.0-0-dev \
    liburing-dev libgnutls28-dev libvulkan-dev libvulkan1 vulkan-tools \
    libx11-dev libxext-dev libxrandr-dev libxcursor-dev libxi-dev libxfixes-dev libxss-dev \
    libxtst-dev libxkbcommon-dev libwayland-dev libwayland-bin libdecor-0-dev \
    libegl-dev libgl-dev libdrm-dev libgbm-dev libdbus-1-dev libudev-dev libgtk-3-dev \
    ovmf

echo "=== [2/5] Installing Rust toolchain ==="
if ! command -v cargo >/dev/null 2>&1; then
    curl --proto '=https' --tlsv1.2 -sSf https://sh.rustup.rs | sh -s -- -y --profile minimal
fi
export PATH="$HOME/.cargo/bin:$PATH"

echo "=== [3/5] Cloning reims-vgpu (${REPO_BRANCH} @ ${REPO_COMMIT}) & vendor/qemu ==="
SRC="$WORK_DIR/reims-vgpu"
if [ ! -d "$SRC/.git" ]; then
    git clone --branch "$REPO_BRANCH" --depth 50 "$REPO_URL" "$SRC"
fi
cd "$SRC"
git checkout "$REPO_COMMIT" || true
git submodule update --init --depth 1 vendor/qemu || git submodule update --init vendor/qemu

# Ensure toolchain pinned by rust-toolchain.toml is installed
if [ -f rust-toolchain.toml ]; then
    rustup show active-toolchain >/dev/null 2>&1 || true
fi

echo "=== [4/5] Building libreims_vgpu + reims-vgpu-compile (Vulkan) ==="
export CARGO_TARGET_DIR="$WORK_DIR/cargo-target"
cargo xtask dist --platform vulkan
DIST="$CARGO_TARGET_DIR/dist-vulkan"
test -f "$DIST/lib/pkgconfig/reims-vgpu.pc"
test -x "$DIST/bin/reims-vgpu-compile"

echo "=== [5/5] Configuring & compiling QEMU x86_64 with KVM + reims-graphics-pci + io_uring ==="
QBUILD="$WORK_DIR/qemu-build"
STAGE="$WORK_DIR/stage"
rm -rf "$QBUILD" "$STAGE"
mkdir -p "$QBUILD" "$STAGE"

cd "$QBUILD"
PKG_CONFIG_PATH="$DIST/lib/pkgconfig${PKG_CONFIG_PATH:+:$PKG_CONFIG_PATH}" \
"$SRC/vendor/qemu/configure" \
    --prefix=/opt/golden-osx/engine \
    --target-list=x86_64-softmmu \
    --enable-kvm \
    --enable-slirp \
    --enable-libusb \
    --enable-gnutls \
    --enable-pa \
    --enable-pipewire \
    --enable-linux-io-uring \
    --enable-gtk \
    --disable-sdl \
    --disable-guest-agent \
    --disable-docs \
    --disable-werror

ninja -C "$QBUILD" -j"$(nproc)"
DESTDIR="$STAGE" ninja -C "$QBUILD" install

ENGINE_STAGE="$STAGE/opt/golden-osx/engine"
install -m 0755 "$DIST/bin/reims-vgpu-compile" "$ENGINE_STAGE/bin/reims-vgpu-compile"
mkdir -p "$ENGINE_STAGE/share/reims/kexts" "$ENGINE_STAGE/share/qemu" "$ENGINE_STAGE/lib"

# Copy ReimsGraphics.rom & guest kexts
ROM_FOUND=$(find "$SRC" "$DIST" -name 'ReimsGraphics.rom' -type f | head -n1 || true)
[ -n "$ROM_FOUND" ] && cp -f "$ROM_FOUND" "$ENGINE_STAGE/share/reims/ReimsGraphics.rom"
if [ -d "$SRC/guest/prebuilt" ]; then
    cp -a "$SRC/guest/prebuilt/." "$ENGINE_STAGE/share/reims/kexts/"
fi

# Ensure OVMF x86_64 firmware is bundled beside QEMU
if [ ! -f "$ENGINE_STAGE/share/qemu/edk2-x86_64-code.fd" ]; then
    for cand in /usr/share/OVMF/OVMF_CODE_4M.fd /usr/share/OVMF/OVMF_CODE.fd /usr/share/qemu/OVMF.fd; do
        if [ -f "$cand" ]; then
            cp -f "$cand" "$ENGINE_STAGE/share/qemu/edk2-x86_64-code.fd"
            break
        fi
    done
fi

# Verify reims-graphics-pci is present in the built binary
"$ENGINE_STAGE/bin/qemu-system-x86_64" -device help | grep -q '"reims-graphics-pci"'
echo "[OK] Verified reims-graphics-pci in qemu-system-x86_64!"

# Package engine tarball
tar -C "$ENGINE_STAGE" -czf "$OUT_DIR/golden-osx-engine-linux-x64.tar.gz" .
ls -lh "$OUT_DIR/golden-osx-engine-linux-x64.tar.gz"
