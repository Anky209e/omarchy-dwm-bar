#!/usr/bin/env bash
set -euo pipefail

REPO="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
PLUGIN_ID="anky.dwm-bar"
PLUGINS_DIR="${XDG_CONFIG_HOME:-$HOME/.config}/omarchy/plugins"
TARGET="$PLUGINS_DIR/$PLUGIN_ID"

shell_running() {
  command -v omarchy-shell >/dev/null 2>&1 && omarchy-shell shell listPlugins >/dev/null 2>&1
}

usage() {
  cat <<'EOF'
Usage: ./scripts/dev.sh <command> [options]

Local development helper for omarchy-dwm-bar:
  link [--force]   Validate, symlink this checkout into ~/.config/omarchy/plugins/, and select it
  unlink           Switch back to omarchy.bar and remove the dev symlink
  reload           Rescan plugins and restart omarchy-shell to pick up QML/Python changes
  check [--runtime] Run validation checks (pass --runtime against a live session)
  doctor           Show local GPU, tool, and host API diagnostics
  smoke [--exercise] Run live shell smoke checks
  status           Show link target, active bar state, and live telemetry
  logs             Follow omarchy-shell user service logs
EOF
}

cmd_link() {
  local force="false"
  if [[ ${1:-} == "--force" ]]; then
    force="true"
  elif [[ -n ${1:-} ]]; then
    echo "Unknown option: $1" >&2
    exit 1
  fi

  python3 -B "$REPO/scripts/check.py"
  mkdir -p "$PLUGINS_DIR"

  if [[ -L $TARGET ]]; then
    local existing
    existing="$(readlink -f "$TARGET" || true)"
    if [[ $existing != "$REPO" ]]; then
      rm -f "$TARGET"
      ln -s "$REPO" "$TARGET"
      echo "Updated dev symlink: $TARGET -> $REPO"
    else
      echo "Dev symlink already active: $TARGET -> $REPO"
    fi
  elif [[ -e $TARGET || -L $TARGET ]]; then
    if [[ $force != "true" ]]; then
      echo "Existing directory at $TARGET is not a symlink." >&2
      echo "Run './scripts/dev.sh link --force' to move it to $TARGET.bak and link this checkout." >&2
      exit 1
    fi
    if [[ -e "${TARGET}.bak" || -L "${TARGET}.bak" ]]; then
      echo "Backup already exists at ${TARGET}.bak; remove or move it before running --force." >&2
      exit 1
    fi
    mv "$TARGET" "${TARGET}.bak"
    ln -s "$REPO" "$TARGET"
    echo "Backed up existing install to ${TARGET}.bak and linked $TARGET -> $REPO"
  else
    ln -s "$REPO" "$TARGET"
    echo "Linked $TARGET -> $REPO"
  fi

  if shell_running; then
    omarchy-shell shell rescanPlugins >/dev/null || true
    omarchy bar use "$PLUGIN_ID"
    echo "Selected $PLUGIN_ID. Run './scripts/dev.sh reload' if bar geometry does not update immediately."
  else
    echo "omarchy-shell is not running; start your session and run: omarchy bar use $PLUGIN_ID"
  fi
}

cmd_unlink() {
  if [[ ! -L $TARGET ]]; then
    echo "No dev symlink at $TARGET"
    exit 0
  fi

  if shell_running; then
    omarchy bar use omarchy.bar || true
    omarchy restart shell || true
  fi

  rm -f "$TARGET"
  echo "Removed dev symlink $TARGET"
  if shell_running; then
    omarchy-shell shell rescanPlugins >/dev/null || true
  fi
}

cmd_reload() {
  if ! shell_running; then
    echo "omarchy-shell is not running." >&2
    exit 1
  fi
  omarchy-shell shell rescanPlugins >/dev/null || true
  omarchy restart shell
  if [[ ${1:-} == "--verify" ]]; then
    python3 -B "$REPO/scripts/check.py" --runtime
  fi
}

cmd_status() {
  echo "Repo: $REPO"
  if [[ -L $TARGET ]]; then
    echo "Link: $TARGET -> $(readlink -f "$TARGET")"
  elif [[ -e $TARGET ]]; then
    echo "Install: $TARGET (non-symlink directory)"
  else
    echo "Link: not installed in $PLUGINS_DIR"
  fi

  if shell_running; then
    echo "Shell: running"
    omarchy plugin list | grep -E "ID|$PLUGIN_ID|omarchy\.bar" || true
    echo "Telemetry:"
    omarchy-shell dwm.bar telemetry 2>/dev/null || echo "  (dwm.bar IPC unavailable)"
  else
    echo "Shell: not running"
  fi
}

cmd_logs() {
  if command -v journalctl >/dev/null 2>&1; then
    exec journalctl --user -u omarchy-shell -n 60 -f
  fi
  echo "journalctl not available" >&2
  exit 1
}

cmd="${1:-help}"
shift || true

case "$cmd" in
  link|setup) cmd_link "$@" ;;
  unlink) cmd_unlink "$@" ;;
  reload|restart) cmd_reload "$@" ;;
  check) exec python3 -B "$REPO/scripts/check.py" "$@" ;;
  doctor) exec python3 -B "$REPO/scripts/doctor.py" "$@" ;;
  smoke) exec python3 -B "$REPO/scripts/smoke.py" "$@" ;;
  status) cmd_status ;;
  logs) cmd_logs ;;
  help|-h|--help) usage ;;
  *)
    echo "Unknown command: $cmd" >&2
    usage >&2
    exit 1
    ;;
esac
