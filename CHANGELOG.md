# Changelog

## 2.7.0

- Add a unified DWM-styled System Monitor panel (`ui/StatsPanel.qml`) when clicking `CPU`, `RAM`, `GPU`, or `TEMP`, with `[1] CPU` / `[2] Memory` / `[3] GPU` tabs, keyboard shortcuts (`1`/`2`/`3`, `Left`/`Right`, `F`/`Space`, `R`, `Escape`), sparklines, per-core usage, RAM/Swap split bar, root disk & network throughput, expandable child PIDs with two-step `SIGTERM`, freeze snapshot pausing worker details polling, and one-shot GPU sampling while asleep or paused.
- Support placing the bar on `top`, `bottom`, `left`, or `right` screen edges cleanly (including vertical widget layouts across workspaces, status, temperature, indicators, divider, music, overflow drawer, settings, tray, and native slots) and live-install/reload synchronization without missing widgets or tray gaps.
- Redesign Settings (`ui/Settings.qml`) and Overflow (`ui/Overflow.qml`) in a balanced DWM layout with Bar edge (`Top`/`Bottom`/`Left`/`Right`) and Bar surface (`Opaque`/`Glassy`/`Clear`) selectors, keyboard tab navigation, transient save toast, dynamic add-on plugin labels, display resolution + compact status cards, and a 2×2 control grid.
- Upgrade **Game mode** (`services/gamemode.py`) to apply and reversibly restore full system gaming optimizations: switches power profile to `performance`, updates user-writable CPU EPP to `performance`, sets Hyprland `animations.enabled = false`, `decoration.blur.enabled = false`, `decoration.shadow.enabled = false`, `decoration.dim_inactive = false`, and `render.direct_scanout = 1`, enables Stay Awake and Do Not Disturb, pauses hardware polling and `cava`, and adds `omarchy-shell dwm.bar.ui gamemode`.
- Improve performance and resource usage with in-process NVML (`ctypes` `libnvidia-ml.so.1` with `nvidia-smi` fallback), non-blocking `sampler_executor`, shared GPU detail updates, streamlined inline `/proc` process parsing, `15` fps `cava`, `3s` staleness timer, and `20s` gated recording checks.
- Harden permissions and safety across `preferences.py`, `gamemode.py`, `worker.py`, `artwork.py`, `DwmBar.qml`, and `Workspaces.qml` (atomic `0600` config/state/backup writes, `O_NOFOLLOW`/FIFO/UID guards, strict Hyprland/EPP allowlists, parent shell `os.getppid()` signal guard, argv execution, and `JSON.stringify` monitor dispatch quoting) with new unit/security suites (`tests/test_security.py`, `tests/test_gamemode.py`, `tests/test_nvml.py`).

## 2.6.6

- Restore live StatusNotifier bitmap states, including Discord microphone/voice-chat icons, without reopening untrusted file paths.
- Retrieve bounded D-Bus pixel arrays on tray revision changes, coalesce updates and generate private PNG frames in the background.
- Keep installed-logo fallback when original bitmap data is unavailable.

## 2.6.5

- Prevent tray clients from passing local paths to synchronous Quickshell image providers.
- Stage validated local PNG/JPEG icons privately in the background; reject special files and unsafe providers across every tray image sink.
- Bound request queues and cache results; retain tray actions with a neutral placeholder for unsupported icons.
- Add FIFO/device/symlink/path-replacement and worker-IPC security regressions.

## 2.6.4

- Hide empty drawers when all corner controls are disabled, and omit empty application-tray headings.
- Add compact-mode native keyboard layout/input-method switching with live per-output labels and no additional polling.
- Keep single-layout keyboard slots collapsed.

## 2.6.3

- Follow hyprmoncfg global workspace numbering without duplicate wrapped labels; preserve existing windows and monitor-local behavior when no global plan is active.
- Fix native/add-on widgets becoming stuck at zero width during startup due to inherited visibility.

## 2.6.2

- Fix local artwork disclosure: owner-only cache directory and atomically written owner-only files, independent of umask.
- Repair legacy image/temporary permissions at worker startup and before reuse. Reject unsafe cache symlinks and fail closed on permission errors.
- Add regressions for private local covers with remote art disabled, legacy cache hits, startup repair and symlink rejection.

## 2.6.1

- Share one theme watcher and lazily build music, settings and drawer contents.
- Stop unused sensor polling without changing visible update rates.
- Cancel queued cover work on close and avoid duplicate cover reloads.
- Close inherited graphics descriptors in the Python worker.
- Add resource cleanup and polling-demand regressions.

## 2.6.0

- Remove the music underline, including the host panel mark.
- Add AMD sysfs utilization, exposed AMD/Intel GPU temperatures and independent missing-sensor handling.
- Select NVIDIA by checked PCI address and preserve discrete GPU sleep protection.
- Detect optional monitor tools, provide fallbacks and show capability diagnostics.
- Reject blocking/non-regular artwork files and validate cached images.
- Add read-only installation diagnostics, portable CI and explicit security/compatibility limits.

## 2.5.0

- Add a per-output adaptive corner drawer with wrapped tray icons and scrolling.
- Keep native and configured plugin panels accessible while their bar icons are collapsed.
- Add Force drawer and focused-output control IPC.
- Add opt-in desktop smoke checks, screenshots, verified compatibility and documented remaining hardware checks.
- Include an optional hyprmoncfg 2.7.0 lifecycle patch; document native Agents startup warnings.

## 2.4.0

- Add visible active markers and readable theme-derived sensor colors.
- Add keyboard focus to music/settings buttons and Escape dismissal.
- Add per-plugin visibility and an appearance reset that preserves display profiles and cover consent.
- Adapt music width per display and document release checks, update and rollback.

## 2.3.2

- Restore configured Agents and monitor widgets in the corner group.
