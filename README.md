# UNI — Universal Linux Installer & Wayland Dotfiles

Interactive Bash installer and desktop configuration suite for **Arch Linux**, **Artix Linux** (`OpenRC`, `Runit`, `s6`, `dinit`), and **Void Linux** (`Runit`, `glibc` / `musl`).

---

## Repository Structure

| Path | Description |
| :--- | :--- |
| `installer` | Main installation engine (partitioning, formatting, base install, chroot setup, services, dotfiles, bootloader). |
| `menu` | Interactive CLI menus, hardware/Geo-IP auto-scanner (`SystemScan`), and storage/swap validation logic sourced by `installer`. |
| `Conf_files/Quickshell/` | Single-file Dynamic Island Wayland shell (`shell.qml`) and session/power wrapper (`qs-session`). |
| `Conf_files/Niri/` & `Hyprland/` | Wayland compositor configurations with coordinated blur, opacity, floating window rules, gestures, and keybindings. |
| `Conf_files/Wallpapers/` & `Wallust/` | Day/Night dynamic theming daemon (`theming`), static/animated wallpapers, `wallust` templates, and offline `wallust` binary fallback. |
| `Conf_files/Waybar/`, `Swaync/`, `Fuzzel/`, `Hyprlock/` | Traditional Wayland shell stack (used when selecting **Traditional** UI instead of **Quickshell**, plus `hypridle.conf`). |
| `Conf_files/Environment/` | Hybrid GPU offload (`10-hybrid-gpu`, `dgpu-run`), `/boot` backup pacman hook (`50-bootbackup.hook`), and Android USB udev rules (`51-android.rules`). |
| `Conf_files/Mango/` | Reference configuration for the MangoWC Wayland compositor. |
| `Conf_files/08-Skeuos-Yellow-Dark_20210202.tar.xz` | Optional GTK / GNOME Shell theme archive. |
| `Conf_files/odin4` | Samsung Odin4 CLI flashing utility for Linux (pairs with `51-android.rules`). |
| `Bootloader/` | Themes for **rEFInd** (`Blur-theme`) and **GRUB** (`Grub-Sekiro` default, `Grub-Eiffel` alternative). |
| `Compendio` | Personal quick-reference notes (`sed`, OpenRC cheatsheet, Steam ReShade, ACPI suspend, Upscayl, Android ROM trees). |

---

## How `installer` and `menu` Work

`installer` requires **root privileges** and an **active internet connection**. On startup it sources `menu`, logs all stdout/stderr output to `/tmp/install_YYYYMMDD_HHMMSS.log`, verifies required repository assets (`Check_required_files`), and registers a global `ERR` trap (`SHOWerror`) that records failures in `Errors` (later copied to `/var/log/installer_errors.log`) and prompts whether to abort or continue.

### Phase 1 — Detection & Interactive Menu (`menu`)
1. **Clock Sync & OS Detection:** synchronizes the live clock via `timedatectl`, `chrony`, `ntp`, or an HTTP Date header fallback, then detects the live distro (`Arch`, `Artix`, or `Void`) and firmware mode (`UEFI` vs. `BIOS`).
2. **Hardware & Environment Scan (`SystemScan`):** automatically inspects:
   - Form factor (**Laptop** via `/sys/class/power_supply/BAT*` vs. **Desktop**) and VM hypervisor (**QEMU/KVM**, **VMware**, **VirtualBox**).
   - CPU vendor (`Intel` / `AMD`), GPU topology (`Intel`, `AMD`, `NVIDIA`, hybrid Optimus), and total RAM.
   - Power capabilities (`/sys/power/mem_sleep`, `/sys/power/state`, Secure Boot/Kernel Lockdown status, and `/sys/class/rtc/rtc0/wakealarm`).
   - Approximate timezone and regional locale via Geo-IP (with `Europe/Rome` / `it_IT.UTF-8` fallback).
3. **Install Mode (`InstallModeSel`):**
   - **This machine (Auto):** locks hardware, power, hibernation, and swap defaults to the scan results and generates a **Host** initramfs.
   - **Personalize:** unlocks manual selection for machine type, VM mode, CPU microcode (including `Both` for portable drives), GPU profile, hibernation, and swap layout, defaulting to a **Universal** portable initramfs.
4. **Configuration Summary & Edit Loop:** before touching any drive, `installer` prints a full summary of all selections and lets you jump back to edit any single parameter. Storage changes automatically re-run `ValidateStorage` to keep LUKS, LVM, swap, and hibernation constraints consistent.

### Phase 2 — Automated Installation Pipeline (`installer`)
Once confirmed, `installer` enables multilib/lib32 (and optionally Artix `[universe]` + Arch `[extra]`/`[multilib]` repos via `ArchRepoSetup`), validates every package against the live remote repository index (`PKGcheck`), and runs 10 sequential stages:

1. **`DiskPartition`:** cleanly unmounts `/mnt`, closes stale LVM/LUKS/RAID holders, wipes the target disk, and creates a GPT table (EFI/ESP + Root + optional Swap partition + BIOS `bios_grub` when in legacy mode). Optionally partitions a secondary data drive.
2. **`FileSystemFormat`:** formats `/boot` (`FAT32`), sets up optional **LUKS2** (with SSD `--allow-discards` and `--perf-no_*_workqueue`), optional **LVM** (`vg0/root`, `vg0/swap`), and formats root as `ext4` or `btrfs` (`@`, `@home`, `@var_log`, `@var_cache`, `@snapshots`, `@swap`). Calculates `resume_offset` for swapfiles and can unify existing secondary LUKS passphrases.
3. **`BaseSystemInstall`:** bootstraps the OS using `pacstrap` (Arch), `basestrap` (Artix), or `xbps-install` / `ROOTFS` tarball (Void).
4. **`FStabGen`:** generates `/etc/fstab` (UUID-based), `/etc/crypttab` (and OpenRC `/etc/conf.d/dmcrypt` with keyfile auto-unlock for secondary encrypted drives or ephemeral random-key encrypted swap), NTFS/exFAT user mount flags, and OpenRC Btrfs swapfile ordering.
5. **`SetupEnvironment`:** configures hostname, `/etc/hosts`, keymap, timezone, UTF-8 locales, and system language.
6. **`PackageInstall`:** installs all validated package groups (base, filesystem, kernel, drivers, audio, networking, Bluetooth, printing, fonts, desktop, utilities).
7. **`KernelSetup`:** writes `/etc/udev/rules.d/80-gpu-pm.rules` (runtime PM for secondary GPUs), `/etc/modprobe.d/nvidia.conf` (D3cold + S0ix + VRAM preservation), and builds the chosen initramfs (`booster` with a custom `95-booster-force.hook`, `dracut`, or `mkinitcpio`).
8. **`ServiceSetup`:** maps and enables services for the active init system (`systemd`, `OpenRC`, `Runit`, `s6`, `dinit`), configures NetworkManager with `iwd`, PipeWire/WirePlumber high-quality Bluetooth codecs (`sbc_xq`, `aac`, `aptx`, `aptx_hd`, `ldac`), `tlp`/`thermald`, `zram`, hibernate/lid policies (`suspend-then-hibernate` with `HibernateOnACPower=no`), and installs `/usr/bin/qs-session` + display manager integration.
9. **`UserSetup`:** creates the user and groups, installs `trizen` + needed AUR packages (`quickshell-git`, `envycontrol`, `cardwire`), configures `kitty`, `pcmanfm-qt` (Home startup, Detailed List, hidden empty `Desktop`/`Applications` places, `lxqt-archiver`, `kitty`), `mpv`, `imv`, `mimeapps.list`, `featherpad` (`Ctrl+T`/`Ctrl+N`/`Ctrl+W`/`Ctrl+Q`/`Ctrl+Shift+Tab`, cyclic tabs), `qt6ct` (Wallust palette + QSS), `wallust`, `theming` (with automatic FeatherPad dark/light sync), MobileSAM ONNX models (~44 MB), XDG portals (`xdg-desktop-portal-lxqt` + `qt6ct` D-Bus/systemd override), compositor configs, `/etc/environment`, and mirrors `~/.config` + D-Bus overrides into `/etc/skel`.
10. **`BootloaderSetup`:** installs and configures the selected bootloader with all kernel parameters (`root`, `subvol=@`, LUKS/LVM flags, `resume`/`resume_offset` or `hibernate=no`, NVIDIA DRM flags, microcode images).

---

## Supported Options & Customization Matrix

| Category | Available Options |
| :--- | :--- |
| **Distros & Init** | Arch (`systemd`), Artix (`OpenRC`, `Runit`, `s6`, `dinit` + optional Arch repos), Void (`Runit`, `glibc`/`musl`, `XBPS`/`ROOTFS`) |
| **Kernels** | `linux`, `linux-lts`, `linux-zen`, `linux-hardened` (Arch/Artix) · `linux`, `linux-lts` (Void) |
| **Initramfs** | `booster`, `mkinitcpio`, `dracut` (`Host` or `Universal` portable mode) |
| **Bootloaders** | `rEFInd` (Blur theme), `GRUB` (Sekiro theme + `grub-btrfs`), `Limine`, `EFISTUB`, `systemd-boot` (Arch), `UKI` (Arch) |
| **Storage & Security** | `ext4`, `btrfs` (6 subvolumes + `snapper`), `LUKS2` full-disk encryption, `LVM` / `LVM on LUKS`, secondary drive format (`ext4`/`btrfs`/`exfat`/`ntfs`) or keep-data mount |
| **Swap & Power** | `zram` (`zstd`), Swap Partition (ephemeral dm-crypt under LUKS), LVM `vg0/swap`, Swapfile (`resume_offset`), `suspend-then-hibernate` on both battery & AC (`HibernateOnACPower=no` — stays suspended on AC and hibernates after delay if unplugged), `tlp` + `thermald` (or `power-profiles-daemon` on Arch DEs) |
| **GPU Profiles** | Intel (`iHD`/`vulkan-intel`), AMD (`radeonsi`/`vulkan-radeon`), NVIDIA (`open`/`proprietary`/`nouveau`/`mesa` + `Native`/`Envycontrol`/`Cardwire`), Hybrid GPU offload (`10-hybrid-gpu` + `dgpu-run`), VM Guests (`QEMU`, `VMware`, `VirtualBox`) |
| **Desktops & DMs** | `Niri`, `Hyprland`, `KDE`, `GNOME`, `LXQt`, `COSMIC`, `None` · DMs: `Quickshell` (integrated lockscreen/autologin), `Greetd`, `Ly`, `LightDM`, `SDDM`, `GDM`, `None` |
| **Niri / Hyprland UI** | **Quickshell** (Dynamic Island bar, launcher, overview, calendar + 14-day Open-Meteo weather + appointments, inline System Tray via `QsMenuOpener`, full Control Center, battery health/ETA/20-10-5% alerts, CPU/Temp/RAM graphs, PAM multi-user lockscreen, animated wallpapers + MobileSAM silhouette transitions) or **Traditional** (`Waybar` + `SwayNC` + `Fuzzel` + `Hyprlock`) |
| **Apps & Portals (Niri/Hyprland)** | `pcmanfm-qt`, `lxqt-archiver`, `featherpad`, `mpv` (video, `hwdec=auto-safe`), `imv` (images) wired via `mimeapps.list` · Portals: `xdg-desktop-portal-lxqt` (`qt6ct`-themed, floating + blur) for `FileChooser`, `gnome` (Niri) / `hyprland` (Hyprland) for `ScreenCast`/`Screenshot`, `gtk` fallback · Floating rules for portals, `lxqt-archiver`, `qt6ct`, `pavucontrol`, Steam secondary windows, and app dialogs |

---

## Quick Start

Boot an Arch, Artix, or Void live ISO with an active internet connection:

```bash
git clone https://github.com/Tarch1/uni
cd uni
chmod +x installer
sudo ./installer
```

---

## Keybindings (Niri / Hyprland)

| Shortcut | Action |
| :--- | :--- |
| `Super + Space` | App Launcher (Quickshell / Fuzzel) |
| `Super + T` / `E` / `B` / `C` | Terminal (`kitty`) / File Manager (`pcmanfm-qt` in `$HOME`) / Browser (`firefox`) / Calculator (`qalc`) |
| `Super + Q` / `F` / `Shift + F` | Close window / Fullscreen / Toggle floating |
| `Super + X` | Cycle column width 50%/100% (Niri) or toggle dwindle/master (Hyprland) |
| `Super + Tab` / `Alt + Tab` | Overview / Smart window switcher (same app first, then workspace) |
| `Super + H` / `Shift + H` | Hide / Restore window (LIFO stack) |
| `Super + N` / `M` | Control Center (or SwayNC) / Toggle top bar |
| `Super + L` / `Shift + L` | Lock screen / Lock & suspend |
| `Super + S` / `Shift + S` | Full-screen / Area screenshot (`grim` + `slurp` + `swappy`) |
| `Super + R` / `Shift + R` | Screen recording (`wf-recorder`: no audio / desktop audio) |
| `Super + Arrows` / `Shift + Arrows` | Move focus / Move & half-screen snap windows |
| `Super + 1..0` / `Shift + 1..0` | Switch workspace / Move window to workspace |
| `Ctrl + Shift + Esc` | System monitor (`btop`) |

---

## Customization

### Quickshell, Compositors & Dynamic Theming
- **Quickshell tuning:** edit the `USER CONFIGURATION & TUNING VARIABLES` block at the top of `~/.config/quickshell/shell.qml` (blur, glass opacity, animation timing, wallpaper transition `swarm`/`crossfade`/`zoom`/`none`, fullscreen/DPMS pause, auto-close delay). Blur, animations, and static/animated wallpapers can also be toggled live from **Control Center → Appearance**.
- **Day/Night schedule & wallpapers:** add images or `.webm`/`.mp4`/`.gif` files under `~/.config/wallpapers/{day,night,day_animated,night_animated}`. Create `~/.config/wallpapers/theming.conf` to override defaults:
  ```bash
  DAY_START_HOUR=7
  NIGHT_START_HOUR=19
  ROTATE_INTERVAL=0          # seconds between automatic wallpaper rotations (0 = disabled)
  DAY_PALETTE="light16"
  NIGHT_PALETTE="dark16"
  ```
  Switch wallpaper mode manually at any time with `theming static` or `theming animated`. The daemon also re-syncs FeatherPad's `darkColorScheme` in `~/.config/featherpad/fp.conf` once FeatherPad closes.
- **Niri / Hyprland:** edit `~/.config/niri/config.kdl` or `~/.config/hypr/hyprland.conf`. Keep the `// qs-blur` and `// qs-shadow` comments in `config.kdl` intact so Quickshell's live UI Blur toggle keeps working.
- **Alternative GRUB theme (`Grub-Eiffel`):** to use `Bootloader/Grub-Eiffel` instead of `Grub-Sekiro`, copy it to `/boot/grub/themes/Grub-Eiffel`, point `GRUB_THEME="/boot/grub/themes/Grub-Eiffel/theme.txt"` in `/etc/default/grub`, and regenerate with `sudo grub-mkconfig -o /boot/grub/grub.cfg`.

---

## Practical Tips & Post-Install Reference

### Hybrid GPU Offload (`dgpu-run`)
On laptops with iGPU + dGPU, `/etc/profile.d/10-hybrid-gpu.sh` keeps the desktop on the integrated GPU so the discrete GPU stays suspended (`D3cold`). To run any program or game on the discrete GPU (NVIDIA Optimus or AMD/Intel secondary GPU):

```bash
dgpu-run <command> [args...]
```

Verify that the dGPU is sleeping when idle (`pm=suspended` on the card with `boot_vga=0`):
```bash
for d in /sys/class/drm/card*/device; do
  echo "$d: boot_vga=$(cat$d/boot_vga 2>/dev/null) pm=$(cat$d/power/runtime_status 2>/dev/null)"
done
```

### Steam Launch Options (dGPU, Ray Tracing, DLSS, Wayland & ReShade)
Set these in **Steam → Game Properties → General → Launch Options**:

- **Run on discrete GPU:**
  ```bash
  dgpu-run %command%
  ```
- **NVIDIA — DirectX 12 Ray Tracing + DLSS / Reflex (Proton / VKD3D-Proton):**
  ```bash
  dgpu-run PROTON_ENABLE_NVAPI=1 PROTON_HIDE_NVIDIA_GPU=0 VKD3D_CONFIG=dxr,dxr11 %command%
  ```
- **AMD — DirectX 12 Ray Tracing (RADV + VKD3D-Proton):**
  ```bash
  dgpu-run RADV_PERFTEST=rt VKD3D_CONFIG=dxr,dxr11 %command%
  ```
- **Native Wayland mode in newer Proton builds (optional):**
  ```bash
  dgpu-run PROTON_ENABLE_WAYLAND=1 %command%
  ```
- **Force X11 for legacy native SDL games that fail under Wayland:**
  ```bash
  SDL_VIDEODRIVER=x11 dgpu-run %command%
  ```
- **Faster Steam startup (avoid runtime `en_US.UTF-8` generation):** uncomment `en_US.UTF-8 UTF-8` in `/etc/locale.gen` and run `sudo locale-gen` (your system language stays whatever is set in `/etc/locale.conf`).
- **ReShade with Steam Proton:** use `reshade-linux.sh` from [kevinlekiller/reshade-steam-proton](https://github.com/kevinlekiller/reshade-steam-proton).

### Customizing GNOME (GTK Themes, Skeuos & Tweaks)
When installing **GNOME**, `gnome-tweaks` and `papirus-icon-theme` are installed automatically. To apply a custom GTK/Shell theme such as the bundled `Conf_files/08-Skeuos-Yellow-Dark_20210202.tar.xz`:

1. **Extract the theme into your user themes folder:**
   ```bash
   mkdir -p ~/.themes
   tar -xJf Conf_files/08-Skeuos-Yellow-Dark_20210202.tar.xz -C ~/.themes/
   ```
2. **Enable GNOME Shell theming:** install/enable the **User Themes** extension (via *Extensions* or *Extension Manager*), then open **GNOME Tweaks → Appearance** to select the theme for **Shell**, **Legacy Applications**, and **Icons** (`Papirus-Dark` / `Papirus-Light`).
3. **Apply theme to GTK4 / libadwaita apps (optional):** symlink the `gtk-4.0` assets of the chosen theme into `~/.config/gtk-4.0/`:
   ```bash
   mkdir -p ~/.config/gtk-4.0
   ln -sf ~/.themes/<ThemeName>/gtk-4.0/{assets,gtk.css,gtk-dark.css} ~/.config/gtk-4.0/
   ```
4. **Useful `gsettings` tweaks:**
   ```bash
   # Prefer dark style globally
   gsettings set org.gnome.desktop.interface color-scheme 'prefer-dark'
   # Add minimize & maximize buttons to titlebars
   gsettings set org.gnome.desktop.wm.preferences button-layout 'appmenu:minimize,maximize,close'
   # Enable touchpad tap-to-click
   gsettings set org.gnome.desktop.peripherals.touchpad tap-to-click true
   ```

### Session & Power Helper (`qs-session`)
`/usr/bin/qs-session` handles session launch and power integration without needing manual root edits:
- `sudo /usr/bin/qs-session --power <bat_profile> <ac_profile> <bat_lid> <ac_lid>` — updates TLP / `power-profiles-daemon` / ACPI platform profile + lid policy.
- `/usr/bin/qs-session --idle <screen_off_min> <sleep_action> <sleep_min>` — regenerates `~/.config/hypr/hypridle.conf` and reloads `hypridle`.
- `/usr/bin/qs-session --suspend [--lock]` — locks the session and triggers `suspend-then-hibernate` (when configured, honoring `HibernateOnACPower=no`) or `suspend`.

### Android Flashing (`odin4` & udev Rules)
`51-android.rules` grants non-root USB access for Samsung (`04e8`) and Google (`18d1`) devices. Combined with `android-tools` (`adb`, `fastboot`) and the bundled `Conf_files/odin4` binary, you can flash Samsung firmware directly from Linux:
```bash
chmod +x Conf_files/odin4
./Conf_files/odin4 -l   # list connected Download Mode devices
```
**Map the repository:**
   ```
   { printf "=========================================\nDIRECTORY STRUCTURE\n=========================================\n"; find uni -not -path '*/.git*' -not -name "dump_repository.txt" -not -name "README.md" -not -name "LICENSE" | sort; find uni -type f -not -path '*/.git*' -not -name "dump_repository.txt" -not -name "README.md" -not -name "LICENSE" ! \( -name "*.ttf" -o -name "*.otf" -o -name "*.pf2" -o -name "*.woff*" -o -name "*.psf" -o -name "*.png" -o -name "*.jpg" -o -name "*.jpeg" -o -name "*.gif" -o -name "*.bmp" -o -name "*.webp" -o -name "*.ico" -o -name "*.svg" -o -name "*.xcf" -o -name "*.zip" -o -name "*.tar" -o -name "*.gz" -o -name "*.xz" -o -name "*.zst" -o -name "*.7z" -o -name "*.iso" -o -name "*.img" -o -name "*.bin" -o -name "*.pdf" -o -name "*.mp3" -o -name "*.mp4" -o -name "*.wav" -o -name "*.ogg" \) -exec sh -c 'for f do if [ ! -s "$f" ]; then printf "\n=========================================\nFILE: %s (Empty file)\n=========================================\n" "$f"; elif grep -Iq . "$f"; then printf "\n=========================================\nFILE: %s\n=========================================\n" "$f"; cat "$f"; fi; done' sh {} +; } > dump_repository.txt
   ```
