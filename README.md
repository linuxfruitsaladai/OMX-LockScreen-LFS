<p align="center">
  <img src="assets/lockscreen-banner.png" alt="OMX-LockScreen-LFS pixel-art banner" width="100%" />
</p>

<h1 align="center">🥗🔐 OMX-LockScreen-LFS</h1>

<p align="center">
  <b>Because a static blurred wallpaper shouldn't guard your Arch bowl.</b><br />
  <sub>An animated Wayland session lock screen plugin (<code>linuxfruitsaladai.omx-lockscreen-lfs</code>) for <a href="https://omarchy.org/">Omarchy</a>, freshly tossed by <b>LinuxFruitSalad-HAZK</b>.</sub>
</p>

---

### 🧪 What's Inside (`cat ~/.config/omx-lock.toml`)

```toml
[recipe]
vibe      = "https://omarchy.org/ HeroPixelField + etched OMARCHY wordmark + OMX-Base 10M OKLCH sync"
runtime   = "Omarchy 4.5 / 4.6+ (Quickshell inside omarchy-shell, Qt 6.12)"
layout    = "Dead-center OMARCHY (50% X, 50% Y) + Omafaze + Password stacked below"
diet      = "1px-per-cell Canvas + run-length fillRect (< 100 KB VRAM, 0% CPU when blanked)"
auth      = ["Password PAM", "Fingerprint (fprintd)", "Omafaze IR Face + Polkit (optional)"]
themes    = "All 22 Omarchy stock palettes + live OMX-Base Studio (1-5c, 500+ presets, Quirky & 10M randomizer)"
```

---

## Showcase

### 1. Guided Setup & OMX-Base Studio Integration (Independent or Synced)
Install standalone in 3 commands or pair with [**OMX-Base-theme**](https://github.com/linuxfruitsaladai/OMX-Base-theme) to set Lock Screen colors (`1–5` OKLab/OKLCH stops, `500` presets, `Quirky` harmony, custom pixel wordmarks) **independently** or **All 3 Together** (Wallpaper + Lock Screen + LUKS):

![OMX-LockScreen-LFS setup and OMX-Base Studio sync](assets/demo-setup-omx-base.gif)

### 2. Lock-In Reveal & `OMARCHY` Wordmark Etch
Staggered Bayer reveal across the pixel field while the `OMARCHY` wordmark etches in (`laseretch`) and settles into the 5-tone gradient logo, dead-centered (`50% X, 50% Y`) above the Omafaze face glyph and password prompt.

![Lock-in reveal and wordmark etch animation](assets/demo-etch-reveal.gif)

<table>
  <tr>
    <td align="center" width="50%">
      <img src="assets/demo-interactive.gif" alt="Interactive pointer glow, typing pulses, click-to-etch, and error shockwave" width="100%" />
      <br />
      <sub><b>2. Hover Glow, Typing Ripples &amp; Click-to-Etch</b></sub>
    </td>
    <td align="center" width="50%">
      <img src="assets/demo-themes.gif" alt="Live Omarchy theme palette synchronization" width="100%" />
      <br />
      <sub><b>3. Live Sync Across 22+ Omarchy Themes</b></sub>
    </td>
  </tr>
</table>

---

## How It Works

### 1. Pixel Field Engine (`PixelFieldModel.js` & `PixelField.qml`)
Ported directly from `omarchy.org`'s `HeroPixelField` and `wordmark-bitmap`:
- **Noise & Dithering**:
  - Generates a wraparound `128×128` smoothed value-noise grid (`VALUE_SEED = 10407530`, 2 passes of 3×3 box blur, min-max normalized) and a `4096`-entry hash noise array (`HASH_SEED = 663316`).
  - Samples two counter-drifting octaves (`NOISE_SCALE = 9`, velocities `(0.14, -0.055)` and `(-0.08, 0.06)`) combined with per-cell sine twinkle, modulated by a radial vignette (`sqrt(nx² + ny² * 0.82)`) and a cubic quiet-zone falloff (`QUIET_RADIUS = 150`, `QUIET_POWER = 3`) around the face tile and password box.
  - Quantizes cell brightness against a blended threshold (`0.78 * bayer8x8 + 0.22 * hashNoise`) into `bg`, `dim`, `mid`, and `lit`.
- **Dual Orbs & 15×15 Pixel Ripples**:
  - Two out-of-phase Lissajous ambient orbs (`H1`, `H2`) plus the live pointer glow (`pointerX`, `pointerY`) illuminate nearby background cells and wordmark pixels (`hover` / `crest`).
  - Periodically (and on mouse click-and-hold release, keystroke, or wrong password), spawns expanding `15×15` pixel ring ripples (`RIPPLE_RING`) with cubic ease-out radius growth.
- **Wordmark Etch Renderer (`wordmarkCanvas`)**:
  - Dedicated overlay canvas sized strictly to the `81×19` `OMARCHY` wordmark (`w-[88%]`, `max-width: 896px`) iterating only over the ~480 lit cells.
  - Supports `laseretch`, `beams`, `decrypt`, `middleout`, and `sweep` sub-cell animations (laser bars, half-blocks, cipher dots, and growing particle squares) settling over `220ms` into the 5-row vertical gradient (`crest → hover → lit → mid → dim`), plus a diagonal shimmer sweep every `5.5s` and subtle crest twinkle.

### 2. CPU, GPU & Memory Optimizations
- **`1px`-per-cell background `Canvas` + nearest-neighbor scaling**: Instead of allocating and rasterizing a full `1920×1080` (`~8 MB`) or `4K` (`~33 MB`) Canvas surface every frame, `fieldCanvas` renders at `gridCols × gridRows` (`~175×100` px, `< 100 KB`) and scales via GPU `Scale` transform with `smooth: false`.
- **Horizontal run-length batching**: Adjacent cells sharing the same palette index in a row are merged into a single `ctx.fillRect(runStart, row, runLen, 1)` call, cutting draw calls several-fold.
- **Precomputed per-cell typed arrays**: Static Bayer/hash thresholds, noise UV coordinates, wordmark masks, intro reveal delays, and a `256`-entry `SIN_LUT` are computed once in `rebuildGrid()`, avoiding `Math.sin()` and threshold math in the render loop.
- **Zero-GC paint tick & squared-distance culling**: Scratch `Float32Array`/`Uint8Array` buffers reuse memory across frames, and `dSq < reachSq` rejects ~95% of cells before calling `Math.sqrt()`.
- **Adaptive FPS & display-blank sleep**: Runs at `~30 FPS` (`34ms`) during ambient motion, steps up to `~40 FPS` (`25ms`) during active etch/pointer/ripple interaction, honors `Style.reduceMotion`, and stops completely (`animateBackground: false`) when unlocked or when `Service.qml` blanks the displays (`displaysBlanked`).
- **No wallpaper subprocesses**: `refreshBackground()` and `refreshPoster()` do not spawn `bash`/`stat`/`ffmpeg` or decode unused wallpaper textures.

### 3. Lock Screen & Authentication Architecture (`Service.qml` & `LockView.qml`)
- Registered as a `keepLoaded: true` `service` plugin with `"omarchy": { "clonedFrom": "omarchy.lock" }` in `manifest.json`, so Omarchy's `shell.qml` grants it trusted `AuthServiceStore` session-lock privileges (`WlSessionLockSurface` + `ext-session-lock`).
- **Layout**: `OMARCHY` wordmark centered at `(50% X, 50% Y)` (matching `omarchy.org` hero scale), with the Omafaze face glyph tile (`FaceGlyph.qml`) and `BorderSurface` password + fingerprint input field stacked symmetrically underneath.
- **Authentication flows**:
  - **Password PAM** (`omarchy-lock-password`) — always available fallback, with dot auto-scaling and wrong-password shake + error shockwave.
  - **Fingerprint PAM** (`omarchy-lock-fingerprint`) — automatic detection via `fprintd` with sleep/wake backoff (`FingerprintModel.js`).
  - **Omafaze Face Auth & Polkit** (`omafaze-lock`, `Polkit.qml`, `Settings.qml`) — optional IR face authentication and Polkit agent; automatically disabled/hidden when `/usr/bin/omafaze` is not present.

---

## File Overview

| File | Purpose |
| --- | --- |
| `manifest.json` | Omarchy plugin manifest (`linuxfruitsaladai.omx-lockscreen-lfs`, `clonedFrom: omarchy.lock`) |
| `Service.qml` | Wayland `WlSessionLockSurface`, preview `PanelWindow`, PAM flows, DPMS blanking, & IPC (`lock`, `omafaze`) |
| `LockView.qml` | Centered `OMARCHY` + Omafaze + password/fingerprint UI and entrance/shake/pulse wiring |
| `PixelField.qml` | Dual-canvas (`fieldCanvas` + `wordmarkCanvas`) renderer, etch engine, orbs, ripples, `1–5c` stops, & live theme + `state.json` watcher |
| `PixelFieldModel.js` | Noise generators, 8×8 Bayer matrix, `81×19` + dynamic `7×11` wordmark bitmap, `15×15` ripple ring, OKLCH math, `13` harmonies, & 22 theme palettes |
| `FaceGlyph.qml`, `EnrollRing.qml`, `Settings.qml`, `Polkit.qml` | Omafaze face status indicator, enrollment UI, and Polkit authentication dialog |
| `install.sh` | Local validation, installation to `~/.config/omarchy/plugins/`, and shell reload helper |

---

## Installation & Usage

### Install from Git (Recommended)
1. Disable any active `omarchy.lock` replacement first:
   ```bash
   omarchy plugin disable omarchy.lock
   # or, if Omafaze is currently active:
   omarchy plugin disable io.github.palprateek.omafaze
   ```
2. Add and enable the plugin:
   ```bash
   omarchy plugin add https://github.com/linuxfruitsaladai/OMX-LockScreen-LFS.git --enable
   ```
3. Restart `omarchy-shell` once so Qt loads the `keepLoaded` lock QML into a fresh engine:
   ```bash
   omarchy restart shell
   ```

### Optional: Customize Lock Screen Independently with OMX-Base Studio
When paired with [**OMX-Base-theme**](https://github.com/linuxfruitsaladai/OMX-Base-theme), `PixelField.qml` watches `~/.local/state/omarchy/omx-base/state.json` live:
- Select **Lock Screen** in OMX-Base Studio (`omarchy-shell background openStudio`) to give your lock screen its own `1–5` color palette, `quirky`/`mixed`/`mono`/`dualtone` harmony, etch mode, and custom wordmark — completely independent of your wallpaper and LUKS screen.
- Or click **All 3 Together** to keep Wallpaper, Lock Screen, and LUKS Boot synchronized automatically.

### Local Development Install
```bash
./install.sh
```

### Commands
```bash
# Preview the lock screen without locking (click anywhere to close)
omarchy-shell lock preview

# Lock the screen
omarchy system lock

# Check lock service status
omarchy-shell lock status

# Validate manifest & QML, rescan, and inspect discovery
PLUGIN_DIR="$HOME/.config/omarchy/plugins/linuxfruitsaladai.omx-lockscreen-lfs"
omarchy plugin validate "$PLUGIN_DIR"
/usr/lib/qt6/bin/qmllint -I "$OMARCHY_PATH/shell" "$PLUGIN_DIR/LockView.qml" "$PLUGIN_DIR/PixelField.qml"
omarchy-shell shell rescanPlugins && omarchy plugin list --json | jq '.[] | select(.id == "linuxfruitsaladai.omx-lockscreen-lfs")'

# Update a Git-installed copy
omarchy plugin update linuxfruitsaladai.omx-lockscreen-lfs && omarchy restart shell
```

### Safe Removal

Removing the plugin unloads it and restores Omarchy's default lock screen (`omarchy.lock`):

```bash
omarchy plugin remove linuxfruitsaladai.omx-lockscreen-lfs
omarchy restart shell
```

If you were previously using Omafaze and want to switch back to it instead of `omarchy.lock`:

```bash
omarchy plugin disable linuxfruitsaladai.omx-lockscreen-lfs
omarchy plugin enable io.github.palprateek.omafaze
omarchy restart shell
```

---

## Security & Privilege Boundary

- Runs as a single `service` plugin inside `omarchy-shell` (`clonedFrom: "omarchy.lock"`, `keepLoaded: true`) — never launches a second Quickshell process.
- Session unlock is gated strictly on PAM success (`omarchy-lock-password`, optional `omarchy-lock-fingerprint`, optional `omafaze-lock`).
- `pkexec /usr/bin/omafaze` in `Settings.qml` uses a fixed binary path and runs only on explicit user interaction in Omafaze settings (never invoked automatically at lock time).
- `install.sh` is strictly user-scoped (`~/.config/omarchy/plugins/`), contains no symlinks, no `curl`/`wget` pipe-to-shell, no sudoers modifications, and no `/tmp` PID files.

---

## Dependencies & License

- **Required**: Omarchy Quattro shell `4.5 / 4.6+` (`quickshell`, Qt `6.12`-compatible) and standard `omarchy-lock-password` PAM config (included with Omarchy).
- **Optional**:
  - `fprintd` — enables fingerprint indicator and unlock if a fingerprint sensor is enrolled.
  - [Omafaze](https://github.com/palprateek/omafaze) (`/usr/bin/omafaze` + `omafaze-lock` PAM) — enables IR face unlock and Omafaze Polkit prompts; automatically hidden if not installed.
- **License**: [MIT](LICENSE) (`"license": "MIT"` in `manifest.json`)
