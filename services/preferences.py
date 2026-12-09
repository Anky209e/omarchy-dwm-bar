"""Validated user preferences; never execute values from configuration."""
import json
import os
from pathlib import Path
import secrets
import stat

DEFAULTS = {
    'fastInterval': 2, 'gpuInterval': 5, 'cpuWarn': 90, 'ramWarn': 90,
    'gpuWarn': 95, 'tempWarm': 75, 'tempHot': 85, 'musicWidth': 240,
    'overflowAlways': False, 'pauseSensors': False, 'sleepAware': True, 'visualizer': True,
    'remoteArtwork': False, 'showCpu': True, 'showRam': True, 'showGpu': True,
    'showVolume': True, 'showTemperature': True, 'showIndicators': True,
    'showTray': True, 'showConnections': True, 'showMusic': True, 'showPlugins': True,
    'monitorDefault': 'full', 'monitors': {}, 'hiddenPlugins': [],
    'trayPinned': [], 'trayHidden': [],
}
RANGES = {'fastInterval': (1, 30), 'gpuInterval': (2, 120), 'cpuWarn': (1, 100),
          'ramWarn': (1, 100), 'gpuWarn': (1, 100), 'tempWarm': (30, 110),
          'tempHot': (40, 120), 'musicWidth': (120, 480)}
MODES = ('full', 'minimal', 'hidden')


def _clean_id_list(value, check):
    if not isinstance(value, list):
        return []
    return list(dict.fromkeys(item for item in value[:64] if isinstance(item, str) and 0 < len(item) <= 128 and check(item)))


def normalize(raw):
    result = dict(DEFAULTS, monitors={}, hiddenPlugins=[], trayPinned=[], trayHidden=[])
    if not isinstance(raw, dict):
        return result
    for key, default in DEFAULTS.items():
        value = raw.get(key, default)
        if key in RANGES:
            low, high = RANGES[key]
            if isinstance(value, (int, float)) and not isinstance(value, bool) and low <= value <= high:
                result[key] = int(value)
        elif isinstance(default, bool):
            if isinstance(value, bool): result[key] = value
        elif key == 'hiddenPlugins' and isinstance(value, list):
            result[key] = _clean_id_list(value, lambda s: all(c.isalnum() or c in '.-_' for c in s))
        elif key in ('trayPinned', 'trayHidden') and isinstance(value, list):
            result[key] = _clean_id_list(value, lambda s: all(ord(c) >= 32 and ord(c) != 127 for c in s))
        elif key == 'monitorDefault' and value in MODES:
            result[key] = value
        elif key == 'monitors' and isinstance(value, dict):
            result[key] = {name: mode for name, mode in list(value.items())[:32]
                           if isinstance(name, str) and 0 < len(name) <= 128
                           and name not in ('__proto__', 'constructor', 'prototype') and mode in MODES}
    if 'pauseSensors' not in raw and isinstance(raw.get('gameMode'), bool):
        result['pauseSensors'] = raw['gameMode']
    hidden_set = set(result['trayHidden'])
    if hidden_set:
        result['trayPinned'] = [item for item in result['trayPinned'] if item not in hidden_set]
    result['tempHot'] = max(result['tempWarm'], result['tempHot'])
    return result


def config_path():
    base = os.environ.get('XDG_CONFIG_HOME') or str(Path.home() / '.config')
    return Path(base) / 'omarchy/dwm-bar.json'


def _read_regular(path, limit=65536):
    fd = os.open(path, os.O_RDONLY | os.O_NONBLOCK | os.O_NOFOLLOW | os.O_CLOEXEC)
    with os.fdopen(fd, 'rb') as stream:
        info = os.fstat(stream.fileno())
        if not stat.S_ISREG(info.st_mode) or info.st_size > limit:
            raise ValueError('Unsafe config file')
        data = stream.read(limit + 1)
        if len(data) > limit:
            raise ValueError('Oversized config file')
        return data


def _write_atomic_private(dir_fd, filename, raw_bytes):
    tmp = f'.dwm-bar-{secrets.token_hex(12)}.tmp'
    fd = os.open(tmp, os.O_WRONLY | os.O_CREAT | os.O_EXCL | os.O_NOFOLLOW | os.O_CLOEXEC, 0o600, dir_fd=dir_fd)
    try:
        with os.fdopen(fd, 'wb') as stream:
            os.fchmod(stream.fileno(), 0o600)
            stream.write(raw_bytes)
            stream.flush()
            os.fsync(stream.fileno())
        os.replace(tmp, filename, src_dir_fd=dir_fd, dst_dir_fd=dir_fd)
    finally:
        try:
            os.unlink(tmp, dir_fd=dir_fd)
        except FileNotFoundError:
            pass


def load(path=None):
    try:
        return normalize(json.loads(_read_regular(path or config_path()).decode('utf-8')))
    except (OSError, ValueError, UnicodeDecodeError):
        return normalize({})


def save(values, path=None):
    path = path or config_path()
    path.parent.mkdir(mode=0o700, parents=True, exist_ok=True)
    dir_fd = os.open(path.parent, os.O_RDONLY | os.O_DIRECTORY | os.O_NOFOLLOW | os.O_CLOEXEC)
    try:
        dir_stat = os.fstat(dir_fd)
        if dir_stat.st_uid != os.geteuid():
            raise PermissionError('Config directory is not owned by user')
        for name in (path.name, path.with_suffix('.json.bak').name):
            try:
                if stat.S_ISLNK(os.lstat(name, dir_fd=dir_fd).st_mode):
                    raise PermissionError('Refusing symlink config target')
            except FileNotFoundError:
                pass
        if path.exists():
            # One bounded owner-only rollback copy; no timestamps accumulate per UI edit.
            existing = _read_regular(path)
            _write_atomic_private(dir_fd, path.with_suffix('.json.bak').name, existing)
        payload = (json.dumps(normalize(values), indent=2) + '\n').encode('utf-8')
        _write_atomic_private(dir_fd, path.name, payload)
    finally:
        os.close(dir_fd)
