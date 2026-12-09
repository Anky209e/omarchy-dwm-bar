import glob
import json
import os
from pathlib import Path
import re
import shutil
import stat
import subprocess
import tempfile

HYPR_GAME_OVERRIDES = (
    ('animations:enabled', 0),
    ('decoration:blur:enabled', 0),
    ('decoration:shadow:enabled', 0),
    ('decoration:dim_inactive', 0),
)

PROFILE_RE = re.compile(r'^[a-z0-9-]+$')


def state_path(env=None):
    source = os.environ if env is None else env
    base = source.get('XDG_STATE_HOME') or str(Path.home() / '.local/state')
    return Path(base) / 'omarchy' / 'dwm-bar-gamemode.json'


def _default_run(argv, env=None):
    return subprocess.run(
        argv,
        capture_output=True,
        text=True,
        timeout=1.5,
        check=False,
        env=env,
    )


def _read_state(path):
    try:
        info = path.lstat()
    except OSError:
        return None
    if stat.S_ISLNK(info.st_mode) or not stat.S_ISREG(info.st_mode) or info.st_size > 65536:
        return None
    try:
        data = json.loads(path.read_text(encoding='utf-8'))
    except (OSError, ValueError, UnicodeDecodeError):
        return None
    return data if isinstance(data, dict) else None


def _write_state(path, payload):
    parent = path.parent
    if parent.is_symlink() or path.is_symlink():
        return False
    try:
        parent.mkdir(parents=True, exist_ok=True)
        os.chmod(parent, 0o700)
        fd, tmp = tempfile.mkstemp(prefix='.dwm-gm-', dir=str(parent))
        try:
            with os.fdopen(fd, 'w', encoding='utf-8') as handle:
                json.dump(payload, handle)
                handle.write('\n')
                handle.flush()
                os.fsync(handle.fileno())
            os.chmod(tmp, 0o600)
            os.replace(tmp, path)
        except Exception:
            if os.path.exists(tmp):
                os.unlink(tmp)
            raise
        return True
    except OSError:
        return False


def _remove_state(path):
    try:
        if path.is_symlink() or not path.exists():
            return
        path.unlink()
    except OSError:
        pass


def _can_hypr(env):
    source = os.environ if env is None else env
    return bool(source.get('HYPRLAND_INSTANCE_SIGNATURE')) and bool(shutil.which('hyprctl'))


def _get_hypr_option(key, run, env):
    try:
        res = run(['hyprctl', '-j', 'getoption', key], env=env)
    except (OSError, subprocess.SubprocessError):
        return None
    if res.returncode != 0 or not res.stdout:
        return None
    try:
        parsed = json.loads(res.stdout)
    except ValueError:
        return None
    if not isinstance(parsed, dict) or 'int' not in parsed:
        return None
    val = parsed.get('int')
    return int(val) if isinstance(val, (int, float)) and not isinstance(val, bool) else None


def _set_hypr_options(pairs, run, env):
    if not pairs:
        return False
    batch = ' ; '.join(f'keyword {key} {val}' for key, val in pairs)
    try:
        res = run(['hyprctl', '--batch', batch], env=env)
        return res.returncode == 0
    except (OSError, subprocess.SubprocessError):
        return False


def _get_power_profile(run, env):
    if not shutil.which('powerprofilesctl'):
        return None
    try:
        res = run(['powerprofilesctl', 'get'], env=env)
    except (OSError, subprocess.SubprocessError):
        return None
    if res.returncode != 0:
        return None
    profile = res.stdout.strip()
    return profile if PROFILE_RE.fullmatch(profile) else None


def _set_power_profile(profile, run, env):
    if not profile or not PROFILE_RE.fullmatch(profile) or not shutil.which('powerprofilesctl'):
        return False
    try:
        res = run(['powerprofilesctl', 'set', profile], env=env)
    except (OSError, subprocess.SubprocessError):
        return False
    if res.returncode != 0:
        return False
    if shutil.which('omarchy-shell'):
        try:
            run(['omarchy-shell', '-q', 'battery', 'refreshPowerProfile'], env=env)
        except (OSError, subprocess.SubprocessError):
            pass
    return True


def _apply_cpu_epp(target='performance', restore_map=None, cpufreq_glob='/sys/devices/system/cpu/cpu*/cpufreq/energy_performance_preference'):
    saved = {}
    changed = 0
    if restore_map is not None:
        for path_str, prev in restore_map.items():
            path = Path(path_str)
            try:
                if path.is_file() and not path.is_symlink() and os.access(path, os.W_OK):
                    path.write_text(str(prev).strip() + '\n', encoding='utf-8')
                    changed += 1
            except OSError:
                pass
        return saved, changed

    for path_str in sorted(glob.glob(cpufreq_glob)):
        path = Path(path_str)
        try:
            if not path.is_file() or path.is_symlink() or not os.access(path, os.W_OK):
                continue
            current = path.read_text(encoding='utf-8').strip()
            if current and current != target:
                saved[path_str] = current
                path.write_text(target + '\n', encoding='utf-8')
                changed += 1
        except OSError:
            pass
    return saved, changed


def status_summary(state):
    if not state or not state.get('active'):
        return {'active': False, 'tweaks': [], 'powerProfile': '', 'hyprApplied': False, 'eppCount': 0}
    tweaks = []
    if state.get('powerApplied'):
        tweaks.append('power:performance')
    if state.get('hyprApplied'):
        tweaks.append('compositor:fx-off')
    if state.get('epp'):
        tweaks.append('cpu:epp-performance')
    return {
        'active': True,
        'tweaks': tweaks,
        'powerProfile': 'performance' if state.get('powerApplied') else '',
        'hyprApplied': bool(state.get('hyprApplied')),
        'eppCount': len(state.get('epp') or {}),
    }


def enable(state_file=None, run=None, env=None, cpufreq_glob='/sys/devices/system/cpu/cpu*/cpufreq/energy_performance_preference'):
    path = Path(state_file) if state_file is not None else state_path(env)
    runner = run or _default_run
    existing = _read_state(path)
    if existing and existing.get('active'):
        if existing.get('powerApplied'):
            _set_power_profile('performance', runner, env)
        if existing.get('hyprApplied') and _can_hypr(env):
            _set_hypr_options(HYPR_GAME_OVERRIDES, runner, env)
        return status_summary(existing)

    snapshot = {
        'active': True,
        'previousPowerProfile': None,
        'powerApplied': False,
        'hypr': {},
        'hyprApplied': False,
        'epp': {},
    }

    prev_profile = _get_power_profile(runner, env)
    if prev_profile is not None:
        snapshot['previousPowerProfile'] = prev_profile
        if prev_profile == 'performance' or _set_power_profile('performance', runner, env):
            snapshot['powerApplied'] = True

    if _can_hypr(env):
        hypr_prev = {}
        for key, _ in HYPR_GAME_OVERRIDES:
            cur = _get_hypr_option(key, runner, env)
            if cur is not None:
                hypr_prev[key] = cur
        if hypr_prev and _set_hypr_options(HYPR_GAME_OVERRIDES, runner, env):
            snapshot['hypr'] = hypr_prev
            snapshot['hyprApplied'] = True

    saved_epp, _ = _apply_cpu_epp('performance', None, cpufreq_glob)
    if saved_epp:
        snapshot['epp'] = saved_epp

    _write_state(path, snapshot)
    return status_summary(snapshot)


def disable(state_file=None, run=None, env=None):
    path = Path(state_file) if state_file is not None else state_path(env)
    existing = _read_state(path)
    if not existing:
        return {'active': False, 'tweaks': [], 'powerProfile': '', 'hyprApplied': False, 'eppCount': 0}

    runner = run or _default_run
    hypr_prev = existing.get('hypr')
    if existing.get('hyprApplied') and isinstance(hypr_prev, dict) and hypr_prev and _can_hypr(env):
        pairs = [(k, int(v)) for k, v in hypr_prev.items() if isinstance(k, str) and isinstance(v, (int, float))]
        _set_hypr_options(pairs, runner, env)

    prev_profile = existing.get('previousPowerProfile')
    if existing.get('powerApplied') and isinstance(prev_profile, str) and prev_profile and prev_profile != 'performance':
        _set_power_profile(prev_profile, runner, env)

    saved_epp = existing.get('epp')
    if isinstance(saved_epp, dict) and saved_epp:
        _apply_cpu_epp(restore_map=saved_epp)

    _remove_state(path)
    return {'active': False, 'tweaks': [], 'powerProfile': '', 'hyprApplied': False, 'eppCount': 0}


def sync(enabled, state_file=None, run=None, env=None, cpufreq_glob='/sys/devices/system/cpu/cpu*/cpufreq/energy_performance_preference'):
    if enabled:
        return enable(state_file=state_file, run=run, env=env, cpufreq_glob=cpufreq_glob)
    return disable(state_file=state_file, run=run, env=env)
