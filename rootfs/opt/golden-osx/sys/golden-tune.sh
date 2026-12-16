#!/usr/bin/env bash
# GoldenOSX-OS v1.5.0 — Low-RAM + KVM + ntfs3 + reims-vgpu udmabuf host tuning
set -u

# 1. Load kernel modules for KVM + zero-copy GPU DMA-BUF + MSR + zram + native in-kernel ntfs3
for mod in kvm kvm_intel kvm_amd udmabuf msr zram ntfs3; do
    modprobe "$mod" 2>/dev/null || true
done

# 2. Ensure /dev/udmabuf and /dev/kvm permissions (accessible to golden user unconditionally)
[ -e /dev/udmabuf ] && chmod 666 /dev/udmabuf 2>/dev/null || true
[ -e /dev/kvm ] && chmod 666 /dev/kvm 2>/dev/null || true

# 2b. Raise udmabuf list_limit & size_limit_mb for large zero-copy guest RAM imports (reims-vgpu)
[ -w /sys/module/udmabuf/parameters/list_limit ] && echo 16384 > /sys/module/udmabuf/parameters/list_limit 2>/dev/null || true
[ -w /sys/module/udmabuf/parameters/size_limit_mb ] && echo 2048 > /sys/module/udmabuf/parameters/size_limit_mb 2>/dev/null || true

# 3. Configure MGLRU min_ttl_ms (recommended by reims-vgpu to protect guest/VRAM pages)
if [ -w /sys/kernel/mm/lru_gen/min_ttl_ms ]; then
    echo 1000 > /sys/kernel/mm/lru_gen/min_ttl_ms 2>/dev/null || true
fi

# 4. Transparent Huge Pages = madvise (reims-vgpu uses MADV_COLLAPSE on memfd guest RAM)
if [ -w /sys/kernel/mm/transparent_hugepage/enabled ]; then
    echo madvise > /sys/kernel/mm/transparent_hugepage/enabled 2>/dev/null || true
fi

# 4b. Low-latency VM dirty writeback + scheduler tuning (reduces disk micro-freezes in macOS)
sysctl -w vm.dirty_background_ratio=5 >/dev/null 2>&1 || true
sysctl -w vm.dirty_ratio=15 >/dev/null 2>&1 || true
sysctl -w vm.dirty_expire_centisecs=500 >/dev/null 2>&1 || true
sysctl -w vm.swappiness=10 >/dev/null 2>&1 || true
sysctl -w kernel.sched_autogroup_enabled=0 >/dev/null 2>&1 || true

# 5. Setup compressed zram swap (50% of physical RAM with zstd, zero SSD wear)
if [ ! -e /dev/zram0 ] || ! swapon --show | grep -q '/dev/zram0'; then
    if [ -e /sys/block/zram0/disksize ]; then
        swapoff /dev/zram0 2>/dev/null || true
        echo 1 > /sys/block/zram0/reset 2>/dev/null || true
        echo zstd > /sys/block/zram0/comp_algorithm 2>/dev/null || true
        mem_kb=$(awk '/MemTotal:/ {print $2}' /proc/meminfo)
        zram_bytes=$(( (mem_kb / 2) * 1024 ))
        echo "$zram_bytes" > /sys/block/zram0/disksize 2>/dev/null || true
        mkswap /dev/zram0 >/dev/null 2>&1 && swapon -p 100 /dev/zram0 2>/dev/null || true
    fi
fi

# 6. Enable KVM halt polling + ignore_msrs=1 (required by macOS XNU kernel under Linux KVM!)
if [ -w /sys/module/kvm/parameters/halt_poll_ns ]; then
    echo 200000 > /sys/module/kvm/parameters/halt_poll_ns 2>/dev/null || true
fi
if [ -w /sys/module/kvm/parameters/ignore_msrs ]; then
    echo 1 > /sys/module/kvm/parameters/ignore_msrs 2>/dev/null || true
fi
if [ -w /sys/module/kvm/parameters/report_ignored_msrs ]; then
    echo 0 > /sys/module/kvm/parameters/report_ignored_msrs 2>/dev/null || true
fi
