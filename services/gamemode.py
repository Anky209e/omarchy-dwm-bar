import glob
import json
import os
from pathlib import Path
import re
import secrets
import shutil
import stat
import subprocess

HYPR_GAME_OVERRIDES = (
    ('animations:enabled', 0),
    ('decoration:blur:enabled', 0),
    ('decoration:shadow:enabled', 0),
    ('decoration:dim_inactive', 0),
    ('render:direct_scanout', 1),
)

ALLOWED_HYPR_KEYS = frozenset(k for k, _ in HYPR_GAME_OVERRIDES)
PROFILE_RE = re.compile(r'^[a-z0-9-]+$')
EPP_RE = re.compile(r'^[a-z_]{1,32}$')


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
        fd = os.open(path, os.O_RDONLY | os.O_NONBLOCK | os.O_NOFOLLOW | os.O_CLOEXEC)
    except OSError:
        return None
    try:
        with os.fdopen(fd, 'rb') as stream:
            info = os.fstat(stream.fileno())
            if not stat.S_ISREG(info.st_mode) or info.st_uid != os.geteuid() or info.st_size > 65536:
                return None
            raw = stream.read(65537)
        if len(raw) > 65536:
            return None
        data = json.loads(raw.decode('utf-8'))
    except (OSError, ValueError, UnicodeDecodeError):
        return None
    return data if isinstance(data, dict) else None


def _write_state(path, payload):
    if path.is_symlink() or path.parent.is_symlink():
        return False
    try:
        path.parent.mkdir(mode=0o700, parents=True, exist_ok=True)
        dir_fd = os.open(path.parent, os.O_RDONLY | os.O_DIRECTORY | os.O_NOFOLLOW | os.O_CLOEXEC)
        try:
            if os.fstat(dir_fd).st_uid != os.geteuid():
                return False
            try:
                if stat.S_ISLNK(os.lstat(path.name, dir_fd=dir_fd).st_mode):
                    return False
            except FileNotFoundError:
                pass
            tmp = f'.dwm-gm-{secrets.token_hex(12)}.tmp'
            fd = os.open(tmp, os.O_WRONLY | os.O_CREAT | os.O_EXCL | os.O_NOFOLLOW | os.O_CLOEXEC, 0o600, dir_fd=dir_fd)
            try:
                with os.fdopen(fd, 'w', encoding='utf-8') as handle:
                    os.fchmod(handle.fileno(), 0o600)
                    json.dump(payload, handle)
                    handle.write('\n')
                    handle.flush()
                    os.fsync(handle.fileno())
                os.replace(tmp, path.name, src_dir_fd=dir_fd, dst_dir_fd=dir_fd)
            finally:
                try:
                    os.unlink(tmp, dir_fd=dir_fd)
                except FileNotFoundError:
                    pass
        finally:
            os.close(dir_fd)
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
    if not isinstance(parsed, dict):
        return None
    if 'bool' in parsed and isinstance(parsed.get('bool'), bool):
        return 1 if parsed['bool'] else 0
    if 'int' in parsed:
        val = parsed.get('int')
        if isinstance(val, (int, float)) and not isinstance(val, bool):
            return int(val)
    return None


def _build_hl_lua(pairs):
    mapping = {k: v for k, v in pairs if k in ALLOWED_HYPR_KEYS}
    parts = []
    if 'animations:enabled' in mapping:
        parts.append(f"animations = {{ enabled = {'true' if mapping['animations:enabled'] else 'false'} }}")
    deco = []
    if 'decoration:blur:enabled' in mapping:
        deco.append(f"blur = {{ enabled = {'true' if mapping['decoration:blur:enabled'] else 'false'} }}")
    if 'decoration:shadow:enabled' in mapping:
        deco.append(f"shadow = {{ enabled = {'true' if mapping['decoration:shadow:enabled'] else 'false'} }}")
    if 'decoration:dim_inactive' in mapping:
        deco.append(f"dim_inactive = {'true' if mapping['decoration:dim_inactive'] else 'false'}")
    if deco:
        parts.append('decoration = { ' + ', '.join(deco) + ' }')
    if 'render:direct_scanout' in mapping:
        val = max(0, min(2, int(mapping['render:direct_scanout'])))
        parts.append(f'render = {{ direct_scanout = {val} }}')
    if not parts:
        return ''
    return 'hl.config({ ' + ', '.join(parts) + ' })'


def _set_hypr_options(pairs, run, env):
    lua = _build_hl_lua(pairs)
    if not lua:
        return False
    try:
        res = run(['hyprctl', 'eval', lua], env=env)
        if res.returncode == 0 and res.stdout.strip().lower() == 'ok':
            return True
    except (OSError, subprocess.SubprocessError):
        pass
    batch = ';'.join(f'keyword {key} {int(val)}' for key, val in pairs if key in ALLOWED_HYPR_KEYS)
    if not batch:
        return False
    try:
        res = run(['hyprctl', '--batch', batch], env=env)
        out = (res.stdout or '').lower()
        return res.returncode == 0 and 'unknown request' not in out and 'error' not in out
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


def _scan_cpu_epp(target='performance', cpufreq_glob='/sys/devices/system/cpu/cpu*/cpufreq/energy_performance_preference'):
    scanned = {}
    for path_str in sorted(glob.glob(cpufreq_glob)):
        path = Path(path_str)
        try:
            if not path.is_file() or path.is_symlink() or not os.access(path, os.W_OK):
                continue
            current = path.read_text(encoding='utf-8').strip()
            if current and current != target and EPP_RE.fullmatch(current):
                scanned[path_str] = current
        except OSError:
            pass
    return scanned


def _apply_cpu_epp(target='performance', restore_map=None, paths=None):
    failed = {}
    written = {}
    changed = 0
    if restore_map is not None:
        for path_str, prev in restore_map.items():
            if not isinstance(path_str, str) or not isinstance(prev, str) or not EPP_RE.fullmatch(prev.strip()):
                continue
            path = Path(path_str)
            if path.name != 'energy_performance_preference':
                continue
            try:
                fd = os.open(path, os.O_WRONLY | os.O_NONBLOCK | os.O_NOFOLLOW | os.O_CLOEXEC)
                with os.fdopen(fd, 'w', encoding='utf-8') as stream:
                    if not stat.S_ISREG(os.fstat(stream.fileno()).st_mode):
                        failed[path_str] = prev
                        continue
                    try:
                        stream.truncate(0)
                    except OSError:
                        pass
                    stream.write(prev.strip() + '\n')
                    changed += 1
            except OSError:
                failed[path_str] = prev
        return failed, changed

    for path_str, prev in (paths or {}).items():
        path = Path(path_str)
        try:
            fd = os.open(path, os.O_WRONLY | os.O_NONBLOCK | os.O_NOFOLLOW | os.O_CLOEXEC)
            with os.fdopen(fd, 'w', encoding='utf-8') as stream:
                if not stat.S_ISREG(os.fstat(stream.fileno()).st_mode):
                    continue
                try:
                    stream.truncate(0)
                except OSError:
                    pass
                stream.write(target + '\n')
                written[path_str] = prev
                changed += 1
        except OSError:
            pass
    return written, changed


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

    # Preserve any un-restored baseline entries from a prior partial disable.
    prior = existing if isinstance(existing, dict) else {}
    prev_profile = prior.get('previousPowerProfile') or _get_power_profile(runner, env)
    hypr_prev = dict(prior.get('hypr') or {})
    if not hypr_prev and _can_hypr(env):
        for key, _ in HYPR_GAME_OVERRIDES:
            cur = _get_hypr_option(key, runner, env)
            if cur is not None:
                hypr_prev[key] = cur
    epp_prev = dict(prior.get('epp') or {})
    for k, v in _scan_cpu_epp('performance', cpufreq_glob).items():
        epp_prev.setdefault(k, v)

    # Persist pending recovery flags + baseline values before mutating any system setting.
    had_power = bool(prior.get('powerApplied'))
    had_hypr = bool(prior.get('hyprApplied'))
    snapshot = {
        'active': True,
        'previousPowerProfile': prev_profile,
        'powerApplied': had_power or (prev_profile is not None),
        'hypr': hypr_prev,
        'hyprApplied': had_hypr or bool(hypr_prev),
        'epp': epp_prev,
    }
    if not _write_state(path, snapshot):
        return {'active': False, 'tweaks': [], 'powerProfile': '', 'hyprApplied': False, 'eppCount': 0}

    power_ok = had_power or (prev_profile is not None and (prev_profile == 'performance' or _set_power_profile('performance', runner, env)))
    snapshot['powerApplied'] = bool(power_ok)

    hypr_ok = had_hypr or (bool(hypr_prev) and _can_hypr(env) and _set_hypr_options(HYPR_GAME_OVERRIDES, runner, env))
    snapshot['hyprApplied'] = bool(hypr_ok)
    if not hypr_ok:
        snapshot['hypr'] = {}

    written_epp, _ = _apply_cpu_epp('performance', None, epp_prev)
    kept_epp = dict(prior.get('epp') or {})
    kept_epp.update(written_epp)
    snapshot['epp'] = kept_epp

    _write_state(path, snapshot)
    return status_summary(snapshot)


def disable(state_file=None, run=None, env=None):
    path = Path(state_file) if state_file is not None else state_path(env)
    existing = _read_state(path)
    if not existing:
        return {'active': False, 'tweaks': [], 'powerProfile': '', 'hyprApplied': False, 'eppCount': 0}

    runner = run or _default_run
    remaining = {
        'active': False,
        'restorePending': False,
        'previousPowerProfile': None,
        'powerApplied': False,
        'hypr': {},
        'hyprApplied': False,
        'epp': {},
    }

    hypr_prev = existing.get('hypr')
    if existing.get('hyprApplied') and isinstance(hypr_prev, dict) and hypr_prev:
        pairs = [
            (k, int(v))
            for k, v in hypr_prev.items()
            if k in ALLOWED_HYPR_KEYS and isinstance(v, (int, float)) and not isinstance(v, bool) and 0 <= int(v) <= 2
        ]
        if pairs and (not _can_hypr(env) or not _set_hypr_options(pairs, runner, env)):
            remaining['hypr'] = dict(pairs)
            remaining['hyprApplied'] = True
            remaining['restorePending'] = True

    prev_profile = existing.get('previousPowerProfile')
    if existing.get('powerApplied') and isinstance(prev_profile, str) and prev_profile and prev_profile != 'performance':
        if not _set_power_profile(prev_profile, runner, env):
            remaining['previousPowerProfile'] = prev_profile
            remaining['powerApplied'] = True
            remaining['restorePending'] = True

    saved_epp = existing.get('epp')
    if isinstance(saved_epp, dict) and saved_epp:
        failed_epp, _ = _apply_cpu_epp(restore_map=saved_epp)
        if failed_epp:
            remaining['epp'] = failed_epp
            remaining['restorePending'] = True

    if remaining['restorePending']:
        _write_state(path, remaining)
        return {
            'active': False,
            'restorePending': True,
            'tweaks': [],
            'powerProfile': '',
            'hyprApplied': remaining['hyprApplied'],
            'eppCount': len(remaining['epp']),
        }

    _remove_state(path)
    return {'active': False, 'tweaks': [], 'powerProfile': '', 'hyprApplied': False, 'eppCount': 0}


def sync(enabled, state_file=None, run=None, env=None, cpufreq_glob='/sys/devices/system/cpu/cpu*/cpufreq/energy_performance_preference'):
    if enabled:
        return enable(state_file=state_file, run=run, env=env, cpufreq_glob=cpufreq_glob)
    return disable(state_file=state_file, run=run, env=env)
