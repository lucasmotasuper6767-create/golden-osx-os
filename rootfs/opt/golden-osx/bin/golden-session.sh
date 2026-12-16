#!/usr/bin/env bash
# GoldenOSX-OS v1.5.0 Wayland Kiosk Session (cage + refined foot terminal -> golden-tui)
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

# Ensure DBus user session bus is exported so PipeWire/WirePlumber can open ALSA hardware sinks!
if [ -S "${XDG_RUNTIME_DIR}/bus" ] && [ -z "${DBUS_SESSION_BUS_ADDRESS:-}" ]; then
    export DBUS_SESSION_BUS_ADDRESS="unix:path=${XDG_RUNTIME_DIR}/bus"
fi

# Start PipeWire audio stack via systemd --user first (proper DBus + logind audio seat), fallback to manual
if command -v systemctl >/dev/null 2>&1; then
    systemctl --user start pipewire pipewire-pulse wireplumber >/dev/null 2>&1 || true
fi
if command -v pipewire >/dev/null 2>&1 && ! pgrep -u "$UID_NUM" pipewire >/dev/null 2>&1; then
    pipewire >/tmp/pipewire.log 2>&1 &
    sleep 0.5
    command -v wireplumber >/dev/null 2>&1 && wireplumber >/tmp/wireplumber.log 2>&1 &
    command -v pipewire-pulse >/dev/null 2>&1 && pipewire-pulse >/tmp/pipewire-pulse.log 2>&1 &
fi
sleep 0.3
if command -v wpctl >/dev/null 2>&1; then
    wpctl set-mute @DEFAULT_AUDIO_SINK@ 0 >/dev/null 2>&1 || true
    wpctl set-volume -l 1.5 @DEFAULT_AUDIO_SINK@ 1.35 >/dev/null 2>&1 || true
fi

# Pick the cleanest modern monospace font installed on the system
PICK_FONT="DejaVu Sans Mono:size=11.5"
if command -v fc-list >/dev/null 2>&1; then
    for cand in "JetBrains Mono" "Fira Code" "Cascadia Mono" "Ubuntu Mono" "Noto Sans Mono" "Liberation Mono" "DejaVu Sans Mono"; do
        if fc-list : family 2>/dev/null | grep -qi "^${cand}$"; then
            PICK_FONT="${cand}:size=11.5"
            break
        fi
    done
fi

# Launch cage Wayland compositor hosting our refined Obsidian + Champagne Gold foot terminal
if command -v cage >/dev/null 2>&1 && command -v foot >/dev/null 2>&1; then
    cage -s -- foot \
        -f "$PICK_FONT" \
        -o dpi-aware=yes \
        -o pad=26x18 \
        -o colors.background=0b0e14 \
        -o colors.foreground=e6edf3 \
        -o colors.regular0=161b22 \
        -o colors.regular1=f87171 \
        -o colors.regular2=34d399 \
        -o colors.regular3=e5c07b \
        -o colors.regular4=38bdf8 \
        -o colors.regular5=c084fc \
        -o colors.regular6=22d3ee \
        -o colors.regular7=e6edf3 \
        -o colors.bright0=64748b \
        -o cursor.color="0b0e14 e5c07b" \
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
