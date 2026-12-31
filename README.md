# Tiny OS (<= 256 MiB, macOS-Inspired Bootable Browser OS)

**Tiny OS** is a hardened, Rufus-flashable, read-only Linux bootable OS designed to run **entirely from a 256 MB USB stick**, using the host PC's **RAM, CPU, and integrated GPU (Intel/AMD)** with a clean **macOS-inspired desktop** and a real, sandboxed **Chromium** browser.

## macOS-Inspired Desktop Features
- **Top Translucent Menu Bar (`waybar`):** Tiny OS logo, active app switcher, centered clock, live host RAM/CPU/network indicators, and power button.
- **Floating Bottom Dock (`waybar`):** Frosted-glass pill dock with **Chromium**, **Terminal (`foot`)**, **Private Window**, **System Info**, and **Restart**.
- **Aqua Window Theme (`labwc`):** Rounded window corners (12px) and left-side macOS traffic-light buttons (red close, yellow minimize, green maximize).
- **Minimal Gradient Wallpaper:** Custom SVG wallpaper (`overlay/usr/share/wallpapers/tiny-os.svg`) with Tiny OS branding.

## Target Size Budget (Hard-Capped at 256 MiB)

| Component | Approx. Compressed Size |
| :--- | :--- |
| Linux LTS kernel (`vmlinuz`) | ~10–14 MB |
| Minimal initramfs (`initrd.img`) | ~3–5 MB |
| GRUB BIOS + UEFI hybrid bootloader | ~4–6 MB |
| Alpine userspace + `labwc` + `waybar` + `swaybg` + `foot` + Mesa iGPU + `nftables` | ~42–58 MB |
| Chromium (`en-US` only, XZ + x86 BCJ SquashFS) | ~110–140 MB |
| **Total `tiny-os.iso`** | **~170–225 MB** |

`build.sh` fails loudly if the final ISO ever exceeds **256 MiB (`268,435,456` bytes)** and outputs a `.sha256` checksum.

## Security Model
- **Read-Only SquashFS Root:** Nothing can modify the OS on the USB stick.
- **Ephemeral RAM Overlay (`tmpfs`):** Everything resets clean on every reboot.
- **`toram` Mode (Default):** Copies the OS into host RAM so you can **unplug the USB stick** after boot.
- **Unprivileged `browser` User:** Desktop and Chromium never run as `root`.
- **Sandboxed Chromium + Managed Policies:** Telemetry, sync, password saving, autofill, popups, geolocation, WebUSB, and Bluetooth disabled; HTTPS-Only mode forced.
- **Default-Deny Firewall (`nftables`):** Zero inbound listening ports (no SSH).
- **Kernel Hardening (`sysctl`):** Full ASLR, `kptr_restrict=2`, `dmesg_restrict=1`, unprivileged eBPF disabled, SYN cookies.
- **UEFI Secure Boot Note:** Disable Secure Boot in BIOS/UEFI to boot this custom unsigned ISO (or sign it with your own MOK key).

## How to Get Your Downloadable `tiny-os.iso`

### Option A — GitHub Actions (Easiest, direct browser download)
1. Push this folder to a GitHub repository.
2. Open **Actions** → **Build Tiny OS ISO** → **Run workflow**.
3. When it finishes (~3–5 min), download **`tiny-os-iso`** (`tiny-os.iso` + `tiny-os.iso.sha256`).

### Option B — Local Build with Docker Desktop on Windows
```powershell
powershell -ExecutionPolicy Bypass -File .\build-windows.ps1
```
Then flash `out\tiny-os.iso` in Rufus.

## How to Flash with Rufus
1. Open **Rufus** → select your USB stick (256 MB+).
2. Click **SELECT** → choose `tiny-os.iso`.
3. Click **START** (choose **DD Image mode** if Rufus asks).
4. Boot from the USB stick and select **Tiny OS (Run in RAM)** or **Low RAM mode**.
