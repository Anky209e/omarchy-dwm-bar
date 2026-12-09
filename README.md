# Omarchy DWM Bar (`2.7.0`)

![Omarchy DWM Bar desktop showcase](docs/screenshots/showcase.png)

A single self-contained Omarchy shell bar plugin (`anky.dwm-bar`) delivering a crisp DWM-style status bar with workspace tags, layout indicator, MPRIS music + cava visualizer, live CPU/RAM/GPU/temperature telemetry, a unified System Monitor panel, reversible system Game Mode, state indicators, native Omarchy controls, and a vendored flat tray. No companion plugins, separate installer, or manual config merging required.

## Install

```bash
omarchy plugin install https://github.com/Anky209e/omarchy-dwm-bar.git --enable
```

`install` is Omarchy's alias for `plugin add`. `--enable` selects **`anky.dwm-bar`** immediately after cloning and validating the manifest.

To update an installed copy:

```bash
omarchy plugin update anky.dwm-bar
```

To switch between bars without removing this plugin:

```bash
omarchy bar use omarchy.bar
omarchy bar use anky.dwm-bar
```

Your original `bar.layout`, idle settings, and unrelated plugins remain intact in `shell.json`. Enabling this plugin sets `bar.id`; at runtime the plugin merges any registered add-on widgets configured in your saved layout into the corner group with duplicates removed.

## Layout & Placement

```text
START  workspaces → layout symbol → music
END    CPU | RAM | GPU | VOL | TEMP | clock | awake/night/recording/DND | connections | add-ons | tray | overflow | settings
```

- **Any screen edge:** Drag the bar to `top`, `bottom`, `left`, or `right` (or pick an edge in **Settings → General → Bar edge**). All widgets automatically switch between horizontal rows and vertical columns without stale tray gaps or missing fallback icons.
- **Surfaces:** Respects `opaque`, `glassy`, and `none` (`Clear`) backgrounds and keeps Hyprland bar blur synchronized (`omarchy-bar background <look>` or **Settings → General → Bar surface**).
- **Workspace tags & layout symbols:** Reads Omarchy monitor blocks or `hyprmoncfg`'s global workspace plan (`o.workspaces.enabled = false`) and renders `[]=` tiled, `|||` scrolling, and `><>` floating indicators.
- **Built-in flat tray:** Vendored under MIT license (`widgets/tray/LICENSE`); appears automatically when applications register tray items.

## Controls

| Item | Action |
| --- | --- |
| Workspace tag | Left click selects; right click opens Omarchy's menu; scroll navigates |
| Layout symbol | Click cycles current workspace layout |
| Music | Left click opens music panel; right click toggles play/pause; middle click skips next |
| `CPU` / `RAM` | Left click opens System Monitor on `[1] CPU` or `[2] Memory`; middle click launches `btop`; right click refreshes once |
| `GPU` / `TEMP` | Left click opens System Monitor on `[3] GPU`; middle click launches `nvtop`; right click refreshes once |
| `VOL` | Left click opens audio controls; right click toggles mute; scroll adjusts volume by 5% (capped at 100%) |
| Clock | Opens Omarchy's calendar |
| Awake / Night / Recording / DND | Toggle stay-awake, night light, screen recording, and Do Not Disturb |
| Connections / Add-ons | Open native network, Bluetooth, audio, power, keyboard layout, and configured plugin panels |
| Tray | Left/middle click activates; right click opens context menu (chevron right-click pins or hides items) |
| Overflow (`...`) | Opens the compact corner drawer on narrower displays or when `Force drawer` is enabled |
| Gear | Opens Bar Settings (`omarchy-shell dwm.bar.ui settings`) |

## System Monitor panel

![System Monitor panel](docs/screenshots/stats.png)

Clicking `CPU`, `RAM`, `GPU`, or `TEMP` opens a unified DWM breakdown popup (`ui/StatsPanel.qml`) fed on demand by the shared worker:

- **Summary strip & tabs:** Live sparkline cards for `CPU`, `RAM`, and `GPU` with warning/temperature highlighting, peak tooltip hints, a compact `Disk /` + `Net: ↓ RX · ↑ TX` readout, and `[1] CPU` / `[2] Memory` / `[3] GPU` tabs.
- **`[1] CPU`:** Average & peak frequency, 1/5/15-minute load averages, per-core horizontal meters, and top CPU-consuming process groups.
- **`[2] Memory`:** Apps, cache/buffers, free memory, and swap breakdown bars plus top RSS consumers.
- **`[3] GPU`:** Vendor/device model, utilization, temperature, VRAM bar, power draw vs. limit, graphics clock, per-application GPU processes (Compute/Graphics badges), and a one-shot **Sample once** button when sleeping or paused.
- **Process inspection & control:** Click any expandable process row (`▸`) to inspect its top PIDs (`PID · CPU% · RSS`) and terminate stray processes via a two-step **`End` → `Kill?`** (`SIGTERM`), restricted strictly to your own UID and never targeting the worker or parent shell.
- **Keyboard shortcuts & freeze:** Press `1` / `2` / `3` or `Left` / `Right` to switch tabs, `F` or `Space` to freeze/unfreeze the snapshot (which also pauses worker detail scanning), `R` to sample once, and `Escape` to close.

## Settings, Overflow & Per-Display Profiles

![Bar settings](docs/screenshots/settings.png)

Open settings from the gear icon or `omarchy-shell dwm.bar.ui settings` (`1`/`2`/`3`, `Left`/`Right`, and `Escape` navigate tabs). All changes save atomically to `${XDG_CONFIG_HOME:-~/.config}/omarchy/dwm-bar.json` (`0600`) with a rollback copy at `dwm-bar.json.bak` (`0600`):

- **`[1] General`:** Live **Bar edge** (`Top`/`Bottom`/`Left`/`Right`) and **Bar surface** (`Opaque`/`Glassy`/`Clear`) buttons, balanced 2×2 switches (`Force drawer`, `Game mode`, `GPU sleep`, `Visualizer`), live diagnostics (`GPU`, system/GPU monitor tool, `cava`), polling & music width fields, cross-clamped thermal/utilization warning thresholds, and two-click **Reset appearance** (preserving display profiles, Game mode, and remote cover opt-in).
- **`[2] Widgets`:** Toggle individual built-in groups plus any discovered third-party add-on plugins using their registered display names.
- **`[3] Displays`:** Set a **Default for new displays** (`monitorDefault`) and choose **Full**, **Minimal** (tags, music, settings), or **Hidden** (zero reserved screen space) per monitor output name, alongside resolution and live `Compact` / `Full` drawer status badges.

![Controls drawer](docs/screenshots/overflow.png)

The Overflow drawer automatically consolidates state toggles, connections (2×2 grid), keyboard layout switcher, configured add-ons, and tray items on narrower displays (`compactFor(name)`) or whenever **Force drawer** is turned on.

## Real Game Mode

Toggle **Game mode** in Settings → General or via IPC (`omarchy-shell dwm.bar.ui gamemode`). When active, the bar saves a private baseline snapshot (`${XDG_STATE_HOME:-~/.local/state}/omarchy/dwm-bar-gamemode.json`, `0600`) and applies reversible system optimizations:

1. **Power & CPU:** Switches `powerprofilesctl` to `performance` (and refreshes Omarchy's battery service), plus sets any user-writable `cpufreq/energy_performance_preference` entries to `performance`.
2. **Hyprland Compositor FX & Scanout:** Uses `hyprctl eval "hl.config({ ... })"` (with `keyword` fallback) to set `animations.enabled = false`, `decoration.blur.enabled = false`, `decoration.shadow.enabled = false`, `decoration.dim_inactive = false`, and `render.direct_scanout = 1`.
3. **Desktop Quiet & Zero Bar Polling:** Enables **Stay awake** and **Do Not Disturb** (only turning them off on exit if Game mode originally enabled them), pauses background CPU/GPU/detail polling and stops `cava`.
4. **Clean Restoration:** Toggling Game mode off—even after a shell restart—restores the exact recorded pre-Game-Mode power profile, Hyprland options, EPP values, idle/DND flags, and deletes the snapshot file. Active tweaks appear in the bordered banner inside Settings → General.

## Music panel & Artwork

- **Real audio visualizer:** Uses `cava` at `15` fps only while the Music popup is open, playback is active, `Visualizer` is enabled, and Game mode is off. Stops immediately when paused, closed, or in Game mode.
- **Private cover staging:** Local PNG/JPEG artwork (`<= 2 MiB`, `<= 4096×4096`) is read non-blocking and staged in `${XDG_CACHE_HOME:-~/.cache}/omarchy/dwm-bar/art` (`0700` dir, `0600` images). Remote artwork is opt-in, HTTPS-only, allowlisted (`i.scdn.co`, `mosaic.scdn.co`, `i.ytimg.com`, `img.youtube.com`, `lastfm.freetls.fastly.net`, `cdn-images.dzcdn.net`, `resources.tidal.com`, `lh3.googleusercontent.com`), and cached up to 32 items; SVGs, unsafe redirects, FIFOs, and symlinks are rejected.

## Architecture, Performance & Sensors

- **Single shared backend:** One persistent `python -B -u` worker (`services/worker.py`) serves every monitor. CPU/RAM/network/disk are read directly from `/proc` and `os.statvfs('/')`, GPU and `/proc/<pid>` detail scans run on a dedicated background `sampler_executor` so audio visualizer frames and tray operations never stall.
- **In-process NVML (`services/nvml.py`):** On active NVIDIA GPUs (`power/runtime_status` != `sleep`/`unknown` when **GPU sleep** is on), telemetry queries `libnvidia-ml.so.1` via `ctypes` (`~0.1–0.2 ms`, zero cold `nvidia-smi` spawns), falling back automatically to `nvidia-smi` if NVML is unavailable. Supports AMD (`gpu_busy_percent` / `vram` / `hwmon`) and Intel (`hwmon` temperature).
- **Tray icon & live bitmap isolation (`services/tray_icons.py`, `services/tray_pixmaps.py`):** Client paths and opaque `qsimage`/`qspixmap` handles never reach Qt unvalidated; live StatusNotifier bitmaps (such as Discord voice/mic states) are fetched over D-Bus (`busctl`) with strict deadlines/bounds and written as private `0600` PNGs (`0700` cache dir, capped at 64 items).

## Security & Permissions

See [SECURITY.md](SECURITY.md) for the full scope. Key boundaries verified by automated tests (`tests/test_security.py`):

- Preferences (`dwm-bar.json`, `dwm-bar.json.bak`), Game mode snapshots (`dwm-bar-gamemode.json`), artwork caches, and tray caches reject symlinks, FIFOs, wrong-UID directories, and enforce owner-only `0600` file / `0700` directory modes regardless of `umask`.
- Game mode restores strictly validate Hyprland option keys and CPU EPP filenames/values from state files to prevent command or path injection.
- System Monitor `SIGTERM` checks process ownership UID (`== os.getuid()`) and blocks `pid <= 1`, non-integer values, `os.getpid()`, and the parent Quickshell process (`os.getppid()`).
- Commands execute via explicit argument arrays (`Quickshell.execDetached([...])` / `subprocess` without `shell=True`), and Hyprland workspace/monitor dispatches encode identifiers with `JSON.stringify`.

## Validation & Local Development

Run the full validation, security, permission, parser, and worker suite:

```bash
./scripts/dev.sh check
omarchy plugin validate .
```

Local development workflow without copying files or reinstalling from GitHub:

```bash
./scripts/dev.sh link       # validate, symlink checkout, rescan, and select anky.dwm-bar
./scripts/dev.sh reload     # rescan and restart omarchy-shell after QML/Python edits
./scripts/dev.sh status     # inspect symlink, active bar, and live dwm.bar telemetry
./scripts/dev.sh doctor     # read-only GPU, tool, and host API diagnostics
./scripts/dev.sh check --runtime  # run full offline suite + active bar geometry check
./scripts/dev.sh unlink     # switch back to omarchy.bar and remove dev symlink
```

Optional runtime smoke test (temporarily exercises panels, drawer, Game mode pause/resume, and display profiles, then restores preferences):

```bash
python3 -B scripts/smoke.py --exercise
```

## Updating, Rollback & Publishing Readiness

- **Updating / Rollback:** `omarchy plugin update anky.dwm-bar` preserves `~/.config/omarchy/dwm-bar.json` and `shell.json`. To remove cleanly on Omarchy 4.5.0-3+ without hitting the host custom-to-stock loader bug (`docs/omarchy-4.5.0-bar-loader-proposed.patch`), run:

  ```bash
  omarchy bar use omarchy.bar
  omarchy restart shell
  omarchy plugin remove anky.dwm-bar
  ```

- **Omarchy Plugin Publish Details:**
  - Plugin ID: `anky.dwm-bar` | Kind: `bar` | Version: `2.7.0` | License: `MIT`
  - Manifest validated cleanly with `omarchy plugin validate .` (single root `manifest.json`, no symlinks inside checkout).
  - Showcase image URL for listing: `https://raw.githubusercontent.com/Anky209e/omarchy-dwm-bar/main/docs/screenshots/showcase.png`

## License

MIT. Workspace code derives from Omarchy. Flat Tray is vendored from [WhiteWebDev/omarchy-flat-tray](https://github.com/WhiteWebDev/omarchy-flat-tray) with its license preserved. See [NOTICE](NOTICE), [LICENSE](LICENSE), and [widgets/tray/LICENSE](widgets/tray/LICENSE).

---

> [!NOTE]
> If you find an issue, bug, or hardware edge case, please [open an issue on GitHub](https://github.com/Anky209e/omarchy-dwm-bar/issues) or [create a pull request](https://github.com/Anky209e/omarchy-dwm-bar/pulls).
