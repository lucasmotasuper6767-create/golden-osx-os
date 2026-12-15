#!/usr/bin/env bash
# GoldenOSX-OS ThinkPad / Intel Unthrottle Service (ThrottleStop Linux replica)
# Replicates user's ThrottleStop.ini for Lenovo ThinkPad E490 (i7-8565U):
#   - Clears BD PROCHOT (MSR 0x1FC bit 0 -> 0) to stop 400 MHz EC/BIOS lockups
#   - Enforces PL1=25W / PL2=29W via Intel RAPL sysfs so Lenovo EC never drops TDP
#   - Sets Intel SpeedShift EPP=performance (0) + governor=performance
#   - Leaves native silicon PROCHOT thermal protection intact (~95-100C safety)
set -u

CONF="/etc/golden-osx/throttle.conf"
ENABLE_UNTHROTTLE=1
DISABLE_BD_PROCHOT=1
PL1_WATTS=25
PL2_WATTS=29
EPP_MODE="performance"
GOVERNOR="performance"
POLL_SECONDS=5

[ -f "$CONF" ] && source "$CONF"

ensure_msr() {
    modprobe msr 2>/dev/null || true
    modprobe intel_rapl_msr 2>/dev/null || true
    modprobe intel_rapl_common 2>/dev/null || true
}

apply_once() {
    [ "${ENABLE_UNTHROTTLE:-1}" = "1" ] || return 0
    ensure_msr

    # 1. Clear BD PROCHOT bit (bit 0) on MSR 0x1FC (IA32_POWER_CTL)
    if [ "${DISABLE_BD_PROCHOT:-1}" = "1" ] && command -v rdmsr >/dev/null 2>&1 && command -v wrmsr >/dev/null 2>&1; then
        local cur_hex
        cur_hex=$(rdmsr -p 0 -x 0x1fc 2>/dev/null || true)
        if [ -n "$cur_hex" ]; then
            local cur_val=$((16#$cur_hex))
            local new_val=$((cur_val & ~1))
            if [ "$new_val" -ne "$cur_val" ]; then
                wrmsr -a 0x1fc "$(printf '0x%x' "$new_val")" 2>/dev/null || true
            fi
        fi
    fi

    # 1b. Raise Lenovo ThinkPad EC temperature throttle offset (MSR 0x1A2 bits 29:24)
    # Lenovo EC often forces 20C offset (throttling at 80C during 3D/GPU+CPU loads!).
    # Setting offset=5 raises trip point safely to 95C (matching Windows ThrottleStop).
    if command -v rdmsr >/dev/null 2>&1 && command -v wrmsr >/dev/null 2>&1; then
        local t_hex
        t_hex=$(rdmsr -p 0 -x 0x1a2 2>/dev/null || true)
        if [ -n "$t_hex" ]; then
            local t_val=$((16#$t_hex))
            local cur_off=$(( (t_val >> 24) & 0x3f ))
            if [ "$cur_off" -gt 5 ]; then
                local new_t=$(( (t_val & ~(0x3f << 24)) | (5 << 24) ))
                wrmsr -a 0x1a2 "$(printf '0x%x' "$new_t")" 2>/dev/null || true
            fi
        fi
    fi

    # 2. Enforce Intel RAPL Package PL1 / PL2 (in microwatts) + MSR 0x610 fallback
    local pl1_uw=$((PL1_WATTS * 1000000))
    local pl2_uw=$((PL2_WATTS * 1000000))
    for rapl in /sys/class/powercap/intel-rapl:0 /sys/class/powercap/intel-rapl-mmio:0; do
        [ -d "$rapl" ] || continue
        [ -w "$rapl/enabled" ] && echo 1 > "$rapl/enabled" 2>/dev/null || true
        [ -w "$rapl/constraint_0_power_limit_uw" ] && echo "$pl1_uw" > "$rapl/constraint_0_power_limit_uw" 2>/dev/null || true
        [ -w "$rapl/constraint_0_time_window_us" ] && echo 28000000 > "$rapl/constraint_0_time_window_us" 2>/dev/null || true
        [ -w "$rapl/constraint_1_power_limit_uw" ] && echo "$pl2_uw" > "$rapl/constraint_1_power_limit_uw" 2>/dev/null || true
        [ -w "$rapl/constraint_1_time_window_us" ] && echo 2440 > "$rapl/constraint_1_time_window_us" 2>/dev/null || true
    done
    # Also enforce PL1/PL2 directly via MSR 0x610 (1/8W units on Intel Core 8th gen) in case Lenovo EC overrides sysfs
    if command -v rdmsr >/dev/null 2>&1 && command -v wrmsr >/dev/null 2>&1; then
        local pu_hex pl_hex
        pu_hex=$(rdmsr -p 0 -x 0x606 2>/dev/null || true)
        pl_hex=$(rdmsr -p 0 -x 0x610 2>/dev/null || true)
        if [ -n "$pu_hex" ] && [ -n "$pl_hex" ]; then
            local p_shift=$(( 16#$pu_hex & 0xf ))
            local p_unit=$(( 1 << p_shift ))
            local pl1_raw=$(( PL1_WATTS * p_unit ))
            local pl2_raw=$(( PL2_WATTS * p_unit ))
            # Keep upper lock/window bits, update PL1 (bits 14:0 + enable bit 15) and PL2 (bits 46:32 + enable bit 47)
            local cur_pl=$((16#$pl_hex))
            if [ $(( (cur_pl >> 63) & 1 )) -eq 0 ]; then
                local new_pl=$(( (cur_pl & ~0x0000ffff0000ffff) | (pl1_raw & 0x7fff) | (1 << 15) | ((pl2_raw & 0x7fff) << 32) | (1 << 47) ))
                wrmsr -p 0 0x610 "$(printf '0x%x' "$new_pl")" 2>/dev/null || true
            fi
        fi
    fi

    # 3. CPU Governor & Intel SpeedShift EPP
    for cpu in /sys/devices/system/cpu/cpu[0-9]*/cpufreq; do
        [ -d "$cpu" ] || continue
        [ -w "$cpu/scaling_governor" ] && echo "$GOVERNOR" > "$cpu/scaling_governor" 2>/dev/null || true
        [ -w "$cpu/energy_performance_preference" ] && echo "$EPP_MODE" > "$cpu/energy_performance_preference" 2>/dev/null || true
    done

    # 4. Intel UHD iGPU RPS boost (prevent 300 MHz idle stutter when scrolling/dragging macOS windows!)
    for card in /sys/class/drm/card[0-9]*; do
        [ -f "$card/gt_max_freq_mhz" ] || [ -f "$card/gt/gt0/rps_max_freq_mhz" ] || continue
        local max_f
        max_f=$(cat "$card/gt_RP0_freq_mhz" 2>/dev/null || cat "$card/gt/gt0/rps_RP0_freq_mhz" 2>/dev/null || cat "$card/gt_max_freq_mhz" 2>/dev/null || echo "")
        if [ -n "$max_f" ]; then
            local target_min=$(( max_f * 70 / 100 ))
            [ "$target_min" -lt 700 ] && target_min=700
            [ "$target_min" -gt "$max_f" ] && target_min="$max_f"
            [ -w "$card/gt_max_freq_mhz" ] && echo "$max_f" > "$card/gt_max_freq_mhz" 2>/dev/null || true
            [ -w "$card/gt_boost_freq_mhz" ] && echo "$max_f" > "$card/gt_boost_freq_mhz" 2>/dev/null || true
            [ -w "$card/gt_min_freq_mhz" ] && echo "$target_min" > "$card/gt_min_freq_mhz" 2>/dev/null || true
            [ -w "$card/gt/gt0/rps_max_freq_mhz" ] && echo "$max_f" > "$card/gt/gt0/rps_max_freq_mhz" 2>/dev/null || true
            [ -w "$card/gt/gt0/rps_boost_freq_mhz" ] && echo "$max_f" > "$card/gt/gt0/rps_boost_freq_mhz" 2>/dev/null || true
            [ -w "$card/gt/gt0/rps_min_freq_mhz" ] && echo "$target_min" > "$card/gt/gt0/rps_min_freq_mhz" 2>/dev/null || true
        fi
    done
}

restore_stock() {
    ensure_msr
    if command -v rdmsr >/dev/null 2>&1 && command -v wrmsr >/dev/null 2>&1; then
        local cur_hex
        cur_hex=$(rdmsr -p 0 -x 0x1fc 2>/dev/null || true)
        if [ -n "$cur_hex" ]; then
            local cur_val=$((16#$cur_hex))
            local new_val=$((cur_val | 1))
            wrmsr -a 0x1fc "$(printf '0x%x' "$new_val")" 2>/dev/null || true
        fi
    fi
    for cpu in /sys/devices/system/cpu/cpu[0-9]*/cpufreq; do
        [ -d "$cpu" ] || continue
        [ -w "$cpu/scaling_governor" ] && echo "powersave" > "$cpu/scaling_governor" 2>/dev/null || true
        [ -w "$cpu/energy_performance_preference" ] && echo "balance_performance" > "$cpu/energy_performance_preference" 2>/dev/null || true
    done
    for card in /sys/class/drm/card[0-9]*; do
        [ -f "$card/gt_RPn_freq_mhz" ] || continue
        local rpn
        rpn=$(cat "$card/gt_RPn_freq_mhz" 2>/dev/null || echo "300")
        [ -w "$card/gt_min_freq_mhz" ] && echo "$rpn" > "$card/gt_min_freq_mhz" 2>/dev/null || true
    done
}

show_status() {
    ensure_msr
    local bd="N/A"
    if command -v rdmsr >/dev/null 2>&1; then
        local hex
        hex=$(rdmsr -p 0 -x 0x1fc 2>/dev/null || true)
        if [ -n "$hex" ]; then
            local v=$((16#$hex))
            if [ $((v & 1)) -eq 0 ]; then bd="DESATIVADO (OK - sem trava de 400 MHz)"; else bd="ATIVADO (BIOS pode derrubar clock!)"; fi
        fi
    fi
    local pl1="N/A" pl2="N/A"
    if [ -r /sys/class/powercap/intel-rapl:0/constraint_0_power_limit_uw ]; then
        pl1="$(($(cat /sys/class/powercap/intel-rapl:0/constraint_0_power_limit_uw) / 1000000)) W"
    fi
    if [ -r /sys/class/powercap/intel-rapl:0/constraint_1_power_limit_uw ]; then
        pl2="$(($(cat /sys/class/powercap/intel-rapl:0/constraint_1_power_limit_uw) / 1000000)) W"
    fi
    local gov="N/A" epp="N/A" mhz="N/A" temp="N/A"
    [ -r /sys/devices/system/cpu/cpu0/cpufreq/scaling_governor ] && gov=$(cat /sys/devices/system/cpu/cpu0/cpufreq/scaling_governor)
    [ -r /sys/devices/system/cpu/cpu0/cpufreq/energy_performance_preference ] && epp=$(cat /sys/devices/system/cpu/cpu0/cpufreq/energy_performance_preference)
    if [ -r /sys/devices/system/cpu/cpu0/cpufreq/scaling_cur_freq ]; then
        mhz="$(($(cat /sys/devices/system/cpu/cpu0/cpufreq/scaling_cur_freq) / 1000)) MHz"
    fi
    for tz in /sys/class/thermal/thermal_zone*; do
        if [ -r "$tz/type" ] && grep -qiE 'x86_pkg_temp|cpu|acpitz' "$tz/type" 2>/dev/null; then
            temp="$(($(cat "$tz/temp" 2>/dev/null || echo 0) / 1000)) C"
            break
        fi
    done
    echo "  Ativo:          ${ENABLE_UNTHROTTLE}"
    echo "  BD PROCHOT:     ${bd}"
    echo "  PL1 / PL2:      ${pl1} / ${pl2} (alvo: ${PL1_WATTS}W / ${PL2_WATTS}W)"
    echo "  Governador/EPP: ${gov} / ${epp}"
    echo "  Clock CPU0:     ${mhz}"
    echo "  Temperatura:    ${temp}"
}

case "${1:-apply}" in
    apply)
        apply_once
        ;;
    daemon)
        while true; do
            [ -f "$CONF" ] && source "$CONF"
            if [ "${ENABLE_UNTHROTTLE:-1}" = "1" ]; then
                apply_once
            fi
            sleep "${POLL_SECONDS:-5}"
        done
        ;;
    disable)
        restore_stock
        ;;
    status)
        show_status
        ;;
    *)
        echo "Usage: $0 {apply|daemon|disable|status}" >&2
        exit 2
        ;;
esac
