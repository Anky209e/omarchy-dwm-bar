"""Adversarial security, input-bounds, symlink, and file-permission tests."""
import importlib.util
import errno
import json
import os
from pathlib import Path
import re
import stat
import sys
import tempfile
import unittest
from unittest.mock import patch

REPO = Path(__file__).resolve().parents[1]
SERVICES = REPO / 'services'
sys.path.insert(0, str(SERVICES))

import artwork
import gamemode
import preferences
import tray_icons
import tray_pixmaps
import worker


class SecurityAndPermissionTests(unittest.TestCase):
    def test_repo_permissions_have_no_world_writable_or_setuid_entries(self):
        for root_dir, dirs, files in os.walk(REPO):
            dirs[:] = [d for d in dirs if d != '.git' and d != '__pycache__']
            for name in dirs + files:
                path = Path(root_dir) / name
                mode = path.lstat().st_mode
                self.assertEqual(mode & stat.S_IWOTH, 0, f'World-writable entry: {path}')
                self.assertEqual(mode & (stat.S_ISUID | stat.S_ISGID), 0, f'SUID/SGID bit set: {path}')
        self.assertTrue(os.access(REPO / 'scripts/dev.sh', os.X_OK))

    def test_preferences_symlink_fifo_bounds_and_private_modes(self):
        with tempfile.TemporaryDirectory(prefix='dwm-sec-pref-') as directory:
            root = Path(directory)
            victim = root / 'victim'
            victim.write_text('UNTOUCHED\n', encoding='utf-8')
            cfg_dir = root / 'cfg'
            cfg_dir.mkdir(mode=0o700)

            link_cfg = cfg_dir / 'dwm-bar.json'
            link_cfg.symlink_to(victim)
            with self.assertRaises(PermissionError):
                preferences.save({'cpuWarn': 55}, link_cfg)
            self.assertEqual(victim.read_text(encoding='utf-8'), 'UNTOUCHED\n')
            # Symlinked config must never be read via load().
            self.assertEqual(preferences.load(link_cfg)['cpuWarn'], preferences.DEFAULTS['cpuWarn'])
            link_cfg.unlink()

            # Real file + symlinked .bak must fail closed without touching victim.
            real_cfg = cfg_dir / 'dwm-bar.json'
            real_cfg.write_text('{"cpuWarn": 70}\n', encoding='utf-8')
            bak_link = cfg_dir / 'dwm-bar.json.bak'
            bak_link.symlink_to(victim)
            with self.assertRaises(PermissionError):
                preferences.save({'cpuWarn': 80}, real_cfg)
            self.assertEqual(victim.read_text(encoding='utf-8'), 'UNTOUCHED\n')
            bak_link.unlink()

            # FIFO must not block load().
            fifo_cfg = cfg_dir / 'fifo.json'
            os.mkfifo(fifo_cfg)
            self.assertEqual(preferences.load(fifo_cfg)['cpuWarn'], preferences.DEFAULTS['cpuWarn'])

            # Permissive umask must still enforce owner-only 0600 modes on save and .bak.
            previous = os.umask(0o000)
            try:
                preferences.save({'cpuWarn': 82}, real_cfg)
            finally:
                os.umask(previous)
            self.assertEqual(stat.S_IMODE(real_cfg.lstat().st_mode), 0o600)
            self.assertEqual(stat.S_IMODE(real_cfg.with_suffix('.json.bak').lstat().st_mode), 0o600)

            with patch.dict(os.environ, {'XDG_CONFIG_HOME': ''}):
                self.assertTrue(preferences.config_path().is_absolute())

    def test_preferences_prototype_pollution_and_injection_bounds(self):
        dirty = {
            'cpuWarn': True,
            'fastInterval': -5,
            'gpuInterval': 999999,
            'tempWarm': 105,
            'tempHot': 40,
            'monitors': {
                '__proto__': 'hidden',
                'constructor': 'hidden',
                'prototype': 'hidden',
                'DP-1': 'minimal',
                'evil\noutput': 'hidden',
            },
            'hiddenPlugins': ['ok.plugin', 'bad plugin;rm -rf', '../escape', 'x' * 200],
            'trayPinned': ['app\x00id', 'discord', 'discord'],
            'trayHidden': ['discord'],
        }
        cleaned = preferences.normalize(dirty)
        self.assertEqual(cleaned['cpuWarn'], preferences.DEFAULTS['cpuWarn'])
        self.assertEqual(cleaned['fastInterval'], preferences.DEFAULTS['fastInterval'])
        self.assertEqual(cleaned['gpuInterval'], preferences.DEFAULTS['gpuInterval'])
        self.assertEqual(cleaned['tempHot'], 105)
        self.assertNotIn('__proto__', cleaned['monitors'])
        self.assertNotIn('constructor', cleaned['monitors'])
        self.assertNotIn('prototype', cleaned['monitors'])
        self.assertEqual(cleaned['hiddenPlugins'], ['ok.plugin'])
        self.assertEqual(cleaned['trayPinned'], [])
        self.assertEqual(cleaned['trayHidden'], ['discord'])

    def test_gamemode_rejects_tampered_state_injection_and_symlinks(self):
        with tempfile.TemporaryDirectory(prefix='dwm-sec-gm-') as directory:
            root = Path(directory)
            victim = root / 'victim'
            victim.write_text('KEEP\n', encoding='utf-8')
            fake_epp = root / 'energy_performance_preference'
            fake_epp.write_text('performance\n', encoding='utf-8')
            state_file = root / 'state/dwm-bar-gamemode.json'
            state_file.parent.mkdir(mode=0o700)

            malicious = {
                'active': True,
                'powerApplied': False,
                'hyprApplied': True,
                'hypr': {
                    'animations:enabled': 1,
                    'exec bash -c pwn': 1,
                    'decoration:blur:enabled': '0; exec pwn',
                },
                'epp': {
                    str(victim): 'balance_performance',
                    str(fake_epp): 'invalid\nvalue',
                },
            }
            state_file.write_text(json.dumps(malicious), encoding='utf-8')
            batches = []

            def fake_run(argv, env=None):
                batches.append(list(argv))
                return type('R', (), {'returncode': 0, 'stdout': 'ok\n', 'stderr': ''})()

            with patch.object(gamemode.shutil, 'which', return_value='/usr/bin/hyprctl'):
                res = gamemode.disable(state_file=state_file, run=fake_run, env={'HYPRLAND_INSTANCE_SIGNATURE': 'sig'})
            self.assertFalse(res['active'])
            self.assertEqual(victim.read_text(encoding='utf-8'), 'KEEP\n')
            self.assertEqual(fake_epp.read_text(encoding='utf-8'), 'performance\n')
            self.assertEqual(batches, [['hyprctl', 'eval', 'hl.config({ animations = { enabled = true } })']])

            # Symlinked parent directory must refuse write.
            sym_parent = root / 'symparent'
            sym_parent.symlink_to(root)
            self.assertFalse(gamemode._write_state(sym_parent / 'gm.json', {'active': True}))

            # Permissive umask must still enforce 0600 on state file.
            out_state = root / 'perm/gm.json'
            prev = os.umask(0o000)
            try:
                self.assertTrue(gamemode._write_state(out_state, {'active': True}))
            finally:
                os.umask(prev)
            self.assertEqual(stat.S_IMODE(out_state.lstat().st_mode), 0o600)

    def test_worker_signal_protects_self_parent_invalid_and_foreign_pids(self):
        instance = worker.Worker()
        events = []
        try:
            with patch.object(worker, 'emit', side_effect=lambda name, **kw: events.append((name, kw))), \
                 patch.object(worker.os, 'kill') as kill_mock, \
                 patch.object(worker.os, 'pidfd_open', side_effect=OSError(errno.ENOSYS, 'no pidfd'), create=True):
                for bad in (-1, 0, 1, True, '1234', None):
                    instance.command({'command': 'signal', 'pid': bad, 'startTime': '100', 'name': 'p'})
                instance.command({'command': 'signal', 'pid': 99999, 'startTime': 'bad', 'name': 'p'})
                instance.command({'command': 'signal', 'pid': os.getpid(), 'startTime': '100', 'name': 'python'})
                instance.command({'command': 'signal', 'pid': os.getppid(), 'startTime': '100', 'name': 'sh'})
                with patch.object(worker, 'read_pid_identity', return_value=(os.getuid() + 1, '100', 'p')):
                    instance.command({'command': 'signal', 'pid': 99999, 'startTime': '100', 'name': 'p'})
                kill_mock.assert_not_called()
            self.assertEqual(
                events,
                [
                    ('signalResult', {'pid': os.getpid(), 'ok': False}),
                    ('signalResult', {'pid': os.getppid(), 'ok': False}),
                    ('signalResult', {'pid': 99999, 'ok': False}),
                ],
            )
        finally:
            instance.executor.shutdown(wait=False, cancel_futures=True)

    def test_dev_sh_force_link_preserves_existing_backup(self):
        dev_sh = (REPO / 'scripts/dev.sh').read_text(encoding='utf-8')
        self.assertNotIn('rm -rf "${TARGET}.bak"', dev_sh)
        self.assertIn('Backup already exists', dev_sh)

    def test_tray_dbus_and_icon_injection_rejected(self):
        with self.assertRaises(ValueError):
            tray_pixmaps.property_value(':1.2;id', '/Item', 'org.kde.StatusNotifierItem', 'Id', 9e9)
        with self.assertRaises(ValueError):
            tray_pixmaps.property_value('org.kde.StatusNotifierItem', '/bad;path', 'org.kde.StatusNotifierItem', 'Id', 9e9)
        for bad in ('', '../etc/passwd', 'image://icon/foo?path=relative', 'image://icon/foo\nbar', 'https://evil.invalid/a.png'):
            self.assertIsNone(tray_icons.local_path(bad), f'Should reject {bad!r}')
        with patch.object(artwork, 'build_opener') as net:
            for bad_url in ('http://i.scdn.co/a.png', 'https://127.0.0.1/a.png', 'https://user:pw@i.scdn.co/a.png'):
                self.assertEqual(artwork.fetch(bad_url, True)['status'], 'blocked')
            net.assert_not_called()

    def test_static_source_has_no_shell_exec_or_eval_primitives(self):
        forbidden = [
            (r'\bshell\s*=\s*True\b', 'shell=True in subprocess'),
            (r'\bos\.system\s*\(', 'os.system call'),
            (r'\beval\s*\(', 'eval call'),
            (r'\bnew\s+Function\s*\(', 'dynamic Function construction'),
            (r'\b(?:Text\.RichText|Text\.StyledText)\b', 'rich/styled text injection surface'),
        ]
        for folder in (REPO / 'services', REPO / 'ui', REPO / 'widgets', REPO / 'DwmBar.qml'):
            targets = [folder] if folder.is_file() else [
                p for p in folder.rglob('*') if p.is_file() and p.suffix in ('.py', '.qml', '.js')
            ]
            for path in targets:
                text = path.read_text(encoding='utf-8')
                for pattern, reason in forbidden:
                    self.assertIsNone(re.search(pattern, text), f'{reason} found in {path}')


if __name__ == '__main__':
    unittest.main()
