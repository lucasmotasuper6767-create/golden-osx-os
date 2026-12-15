#!/usr/bin/env bash
# GoldenOSX-OS Wayland Kiosk Session (cage + ultra-light foot terminal -> golden-tui)
set -u

UID_NUM="$(id -u)"
GID_NUM="$(id -g)"
export XDG_RUNTIME_DIR="${XDG_RUNTIME_DIR:-/run/user/${UID_NUM}}"
if [ ! -d "$XDG_RUNTIME_DIR" ] || [ ! -w "$XDG_RUNTIME_DIR" ]; then
    sudo mkdir -p "$XDG_RUNTIME_DIR"
    sudo chown "${UID_NUM}:${GID_NUM}" "$XDG_RUNTIME_DIR"
    sudo chmod 700 "$XDG_RUNTIME_DIR"
fi

export XDG_SESSION_TYPE=wayland
export WLR_NO_HARDWARE_CURSORS=0
export MOZ_ENABLE_WAYLAND=1
export GDK_BACKEND=wayland
export QT_QPA_PLATFORM=wayland
# Do NOT force SDL_VIDEODRIVER: let reims-vgpu's SDL3 auto-select Wayland or XWayland cleanly!

# Raise open-file descriptor limit for reims-vgpu memfd/dmabuf views
ulimit -n 65536 2>/dev/null || true

# Start PipeWire audio daemon if installed
if command -v pipewire >/dev/null 2>&1 && ! pgrep -u "$UID_NUM" pipewire >/dev/null 2>&1; then
    pipewire >/tmp/pipewire.log 2>&1 &
    sleep 0.4
    command -v wireplumber >/dev/null 2>&1 && wireplumber >/tmp/wireplumber.log 2>&1 &
    command -v pipewire-pulse >/dev/null 2>&1 && pipewire-pulse >/tmp/pipewire-pulse.log 2>&1 &
fi

# Launch cage Wayland compositor hosting our lightweight foot terminal + GoldenOSX-OS TUI
if command -v cage >/dev/null 2>&1 && command -v foot >/dev/null 2>&1; then
    cage -s -- foot \
        -f "DejaVu Sans Mono:size=11" \
        -o colors.background=0d1117 \
        -o colors.foreground=e6edf3 \
        -o pad=14x10 \
        /opt/golden-osx/bin/golden-tui 2>/tmp/cage.log
    rc=$?
    if [ "$rc" -ne 0 ]; then
        echo ""
        echo "  [!] cage encerrou (rc=$rc) — abrindo painel GoldenOSX-OS direto no terminal..."
        echo "      (Log em /tmp/cage.log)"
        sleep 2
        exec /opt/golden-osx/bin/golden-tui
    fi
else
    exec /opt/golden-osx/bin/golden-tui
fi
