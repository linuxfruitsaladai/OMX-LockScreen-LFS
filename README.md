# OMX-LockScreen-LFS

Animated Omarchy lock screen plugin (`zammy.omx-lockscreen-lfs`) inspired by the pixel-field background and etched `OMARCHY` wordmark on [omarchy.org](https://omarchy.org/), with password, fingerprint, and optional [Omafaze](https://github.com/palprateek/omafaze) face authentication.

## Features

- **Website-faithful animated background**: 8×8 Bayer-dithered smoothed value noise, dual wandering orbs, interactive hover glow, click-and-hold pixel ring ripples, and automatic theme palette matching for all 22 Omarchy themes (plus fallback derivation for custom themes).
- **Centered hero layout & animated `OMARCHY` wordmark**: Centered `OMARCHY` bitmap wordmark with sub-cell etch effects (`laseretch`, `beams`, `decrypt`, `middleout`, `sweep`), diagonal shimmer, clickable re-etch, and prompt ripple feedback on typing or wrong password.
- **Low CPU, GPU & memory footprint**: Uses a `1px`-per-cell background `Canvas` with horizontal run-length `fillRect` batching, precomputed lookup tables, adaptive frame rate (~30 FPS idle / ~40 FPS active), and pauses completely when displays are blanked or unlocked.
- **Full authentication support**: Supports Omarchy PAM password unlock, fingerprint (`fprintd`), and Omafaze IR face unlock + Polkit prompts (gracefully falling back to password/fingerprint when Omafaze is not installed).

## Install as an Omarchy Plugin (from Git)

1. Disable any currently active `omarchy.lock` provider (`omarchy.lock` or `io.github.palprateek.omafaze`):

   ```bash
   omarchy plugin disable omarchy.lock
   ```

2. Add and enable the plugin from Git:

   ```bash
   omarchy plugin add https://github.com/LinuxFruitSalad-HAZK/OMX-LockScreen-LFS.git --enable
   ```

3. Restart `omarchy-shell` once so Qt loads the new `keepLoaded` lock screen QML cleanly:

   ```bash
   omarchy restart shell
   ```

## Local Development Install

To validate, install, and reload from a local checkout:

```bash
./install.sh
```

## Preview, Lock & Update

```bash
# Preview the lock screen without locking (click anywhere to close)
omarchy-shell lock preview

# Lock screen normally
omarchy system lock

# Update a Git-installed copy
omarchy plugin update zammy.omx-lockscreen-lfs && omarchy restart shell
```
