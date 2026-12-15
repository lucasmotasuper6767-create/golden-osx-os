# GoldenOSX-OS

Minimal **Debian + `cage` (Wayland) + Linux 7.3+ (XanMod) + KVM + `reims-vgpu` (Vulkan 1.3 DMA-BUF)** Live & SSD-installable OS built to boot and run **macOS 27 Golden Gate (`26B131`, x86_64)** at full speed on laptops with 8 GB+ RAM (including Lenovo ThinkPad E490).

## Features
- **~250 MB idle host RAM**: minimal Debian Trixie + `cage` Wayland kiosk + `foot` terminal (zero GNOME/KDE/XFCE overhead).
- **Linux 7.3+ (XanMod `x64v3`)**: satisfies `reims-graphics-pci` Linux >= 7.2 requirement, with `KVM`, `/dev/udmabuf` zero-copy DMA-BUF, `io_uring`, `zram` (`zstd`), and `MGLRU`.
- **Smart RAM auto-tuning**: `4300 MB` on 8 GB hosts (leaving ~3.5 GB for SSD page cache + Intel UHD 620 Vulkan VRAM), auto-scaling to `6500 MB` on 12 GB hosts and `8192 MB+` on 16 GB+ hosts.
- **Native ThinkPad / Intel Unthrottle (`golden-throttle`)**: replicates ThrottleStop (`BD PROCHOT` off via MSR `0x1FC`, `PL1=25W` / `PL2=29W` via Intel RAPL, `SpeedShift EPP=performance`) to stop 400 MHz BIOS throttling while keeping silicon thermal protection intact.
- **1-Click Windows VM Importer**: auto-detects existing `gg-reims` `disk.qcow2` + `opencore.img` from your Windows NTFS partition so you never have to rebuild macOS 27.
- **Automatic OTA Updates**: checks GitHub Releases on boot (and via Menu `[5]`) and asks before updating scripts, TUI, and engine — no need to re-flash your USB stick.
- **Built-in SSD Installer**: test on a Live USB first, then install onto a dedicated SSD partition in dual-boot with Windows via Menu `[6]`.

## Building the ISO on GitHub Actions
1. Push this repository to GitHub (e.g. `https://github.com/<your-user>/golden-osx-os`).
2. Open the **Actions** tab → **Build GoldenOSX-OS ISO & OTA Bundle** → click **Run workflow**.
3. Wait ~25–35 minutes and download `GoldenOSX-OS-v1.0.0-x86_64.iso` from the **Releases** page.
4. Flash to a USB drive with **Rufus** (DD mode) or **Ventoy**, disable Secure Boot in BIOS (required for unsigned XanMod kernel), and boot!
