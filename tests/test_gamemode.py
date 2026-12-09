import importlib.util
from pathlib import Path
import tempfile
import types
import unittest
from unittest.mock import patch

spec = importlib.util.spec_from_file_location('gamemode', Path(__file__).resolve().parents[1] / 'services/gamemode.py')
gamemode = importlib.util.module_from_spec(spec)
spec.loader.exec_module(gamemode)


class GameModeTests(unittest.TestCase):
    def test_enable_reapply_and_disable_restores_exact_baseline(self):
        with tempfile.TemporaryDirectory(prefix='dwm-gm-test-') as directory:
            root = Path(directory)
            state_file = root / 'state/dwm-bar-gamemode.json'
            epp_files = []
            for cpu in ('cpu0', 'cpu1'):
                epp = root / f'sys/{cpu}/cpufreq/energy_performance_preference'
                epp.parent.mkdir(parents=True)
                epp.write_text('balance_performance\n', encoding='utf-8')
                epp_files.append(epp)

            calls = []
            current_profile = {'value': 'balanced'}
            hypr_vals = {
                'animations:enabled': True,
                'decoration:blur:enabled': False,
                'decoration:shadow:enabled': True,
                'decoration:dim_inactive': False,
                'render:direct_scanout': 0,
            }

            def fake_run(argv, env=None):
                calls.append(list(argv))
                if argv[:2] == ['powerprofilesctl', 'get']:
                    return types.SimpleNamespace(returncode=0, stdout=current_profile['value'] + '\n', stderr='')
                if argv[:2] == ['powerprofilesctl', 'set']:
                    current_profile['value'] = argv[2]
                    return types.SimpleNamespace(returncode=0, stdout='', stderr='')
                if argv[:3] == ['hyprctl', '-j', 'getoption']:
                    key = argv[3]
                    val = hypr_vals[key]
                    if isinstance(val, bool):
                        return types.SimpleNamespace(returncode=0, stdout=f'{{"bool": {str(val).lower()}}}', stderr='')
                    return types.SimpleNamespace(returncode=0, stdout=f'{{"int": {val}}}', stderr='')
                if argv[:2] == ['hyprctl', 'eval']:
                    lua = argv[2]
                    if 'animations = { enabled = false }' in lua:
                        hypr_vals['animations:enabled'] = False
                    elif 'animations = { enabled = true }' in lua:
                        hypr_vals['animations:enabled'] = True
                    if 'blur = { enabled = false }' in lua:
                        hypr_vals['decoration:blur:enabled'] = False
                    elif 'blur = { enabled = true }' in lua:
                        hypr_vals['decoration:blur:enabled'] = True
                    if 'shadow = { enabled = false }' in lua:
                        hypr_vals['decoration:shadow:enabled'] = False
                    elif 'shadow = { enabled = true }' in lua:
                        hypr_vals['decoration:shadow:enabled'] = True
                    if 'dim_inactive = false' in lua:
                        hypr_vals['decoration:dim_inactive'] = False
                    elif 'dim_inactive = true' in lua:
                        hypr_vals['decoration:dim_inactive'] = True
                    for val in (0, 1, 2):
                        if f'direct_scanout = {val}' in lua:
                            hypr_vals['render:direct_scanout'] = val
                    return types.SimpleNamespace(returncode=0, stdout='ok\n', stderr='')
                if argv[:2] == ['hyprctl', '--batch']:
                    for part in argv[2].split(';'):
                        tokens = part.strip().split()
                        if len(tokens) == 3 and tokens[0] == 'keyword':
                            if tokens[1] == 'render:direct_scanout':
                                hypr_vals[tokens[1]] = int(tokens[2])
                            else:
                                hypr_vals[tokens[1]] = int(tokens[2]) != 0
                    return types.SimpleNamespace(returncode=0, stdout='ok\n', stderr='')
                return types.SimpleNamespace(returncode=0, stdout='', stderr='')

            env = {'HYPRLAND_INSTANCE_SIGNATURE': 'test-sig'}
            cpufreq_glob = str(root / 'sys/cpu*/cpufreq/energy_performance_preference')
            with patch.object(gamemode.shutil, 'which', side_effect=lambda name: f'/usr/bin/{name}'):
                enabled = gamemode.enable(state_file=state_file, run=fake_run, env=env, cpufreq_glob=cpufreq_glob)
                self.assertEqual(enabled['active'], True)
                self.assertEqual(enabled['powerProfile'], 'performance')
                self.assertEqual(enabled['hyprApplied'], True)
                self.assertEqual(enabled['eppCount'], 2)
                self.assertEqual(current_profile['value'], 'performance')
                self.assertFalse(hypr_vals['animations:enabled'])
                self.assertEqual(hypr_vals['render:direct_scanout'], 1)
                for epp in epp_files:
                    self.assertEqual(epp.read_text(encoding='utf-8').strip(), 'performance')

                # Calling enable again when already active must preserve the original baseline.
                again = gamemode.enable(state_file=state_file, run=fake_run, env=env, cpufreq_glob=cpufreq_glob)
                self.assertEqual(again['active'], True)

                disabled = gamemode.disable(state_file=state_file, run=fake_run, env=env)
                self.assertEqual(disabled['active'], False)
                self.assertEqual(current_profile['value'], 'balanced')
                self.assertTrue(hypr_vals['animations:enabled'])
                self.assertFalse(hypr_vals['decoration:blur:enabled'])
                self.assertTrue(hypr_vals['decoration:shadow:enabled'])
                self.assertEqual(hypr_vals['render:direct_scanout'], 0)
                for epp in epp_files:
                    self.assertEqual(epp.read_text(encoding='utf-8').strip(), 'balance_performance')
                self.assertFalse(state_file.exists())

    def test_disable_without_state_is_noop(self):
        with tempfile.TemporaryDirectory(prefix='dwm-gm-noop-') as directory:
            calls = []
            result = gamemode.disable(
                state_file=Path(directory) / 'missing.json',
                run=lambda argv, env=None: calls.append(argv),
            )
            self.assertEqual(result['active'], False)
            self.assertEqual(calls, [])

    def test_symlink_state_file_is_ignored(self):
        with tempfile.TemporaryDirectory(prefix='dwm-gm-sym-') as directory:
            root = Path(directory)
            target = root / 'untouched.json'
            target.write_text('{"active": false}\n', encoding='utf-8')
            link = root / 'state.json'
            link.symlink_to(target)
            with patch.object(gamemode.shutil, 'which', return_value=None):
                res = gamemode.enable(state_file=link, env={}, cpufreq_glob=str(root / 'none/*'))
                self.assertFalse(res['active'])
            self.assertEqual(target.read_text(encoding='utf-8'), '{"active": false}\n')

    def test_recovery_state_saved_before_mutation_and_retained_on_restore_failure(self):
        with tempfile.TemporaryDirectory(prefix='dwm-gm-retry-') as directory:
            root = Path(directory)
            state_file = root / 'state/dwm-bar-gamemode.json'
            state_seen_at_set = {'value': False}
            profile = {'value': 'balanced'}
            hypr_vals = {'animations:enabled': True}
            allow_hypr_restore = {'value': False}

            def fake_run(argv, env=None):
                if argv[:2] == ['powerprofilesctl', 'get']:
                    return types.SimpleNamespace(returncode=0, stdout=profile['value'] + '\n', stderr='')
                if argv[:2] == ['powerprofilesctl', 'set']:
                    # Baseline snapshot must already exist on disk before first setting mutation.
                    if argv[2] == 'performance':
                        state_seen_at_set['value'] = state_file.exists()
                    profile['value'] = argv[2]
                    return types.SimpleNamespace(returncode=0, stdout='', stderr='')
                if argv[:3] == ['hyprctl', '-j', 'getoption']:
                    key = argv[3]
                    if key == 'animations:enabled':
                        return types.SimpleNamespace(returncode=0, stdout='{"bool": true}', stderr='')
                    return types.SimpleNamespace(returncode=1, stdout='', stderr='')
                if argv[:2] == ['hyprctl', 'eval']:
                    if 'enabled = true' in argv[2] and not allow_hypr_restore['value']:
                        return types.SimpleNamespace(returncode=1, stdout='error', stderr='')
                    hypr_vals['animations:enabled'] = 'enabled = true' in argv[2]
                    return types.SimpleNamespace(returncode=0, stdout='ok\n', stderr='')
                if argv[:2] == ['hyprctl', '--batch']:
                    if '1' in argv[2] and not allow_hypr_restore['value']:
                        return types.SimpleNamespace(returncode=1, stdout='error', stderr='')
                    return types.SimpleNamespace(returncode=0, stdout='ok\n', stderr='')
                return types.SimpleNamespace(returncode=0, stdout='', stderr='')

            env = {'HYPRLAND_INSTANCE_SIGNATURE': 'sig'}
            with patch.object(gamemode.shutil, 'which', side_effect=lambda n: f'/usr/bin/{n}'):
                gamemode.enable(state_file=state_file, run=fake_run, env=env, cpufreq_glob=str(root / 'none/*'))
                self.assertTrue(state_seen_at_set['value'])
                self.assertEqual(profile['value'], 'performance')
                self.assertFalse(hypr_vals['animations:enabled'])

                # Hyprland restore fails on first disable: power succeeds and clears, Hyprland remains on disk.
                partial = gamemode.disable(state_file=state_file, run=fake_run, env=env)
                self.assertEqual(profile['value'], 'balanced')
                self.assertTrue(partial['restorePending'])
                self.assertTrue(partial['hyprApplied'])
                self.assertTrue(state_file.exists())

                # Retry succeeds and removes state file.
                allow_hypr_restore['value'] = True
                done = gamemode.disable(state_file=state_file, run=fake_run, env=env)
                self.assertFalse(done.get('restorePending', False))
                self.assertTrue(hypr_vals['animations:enabled'])
                self.assertFalse(state_file.exists())

    def test_mid_enable_exit_still_restores_mutated_settings(self):
        with tempfile.TemporaryDirectory(prefix='dwm-gm-crash-') as directory:
            root = Path(directory)
            state_file = root / 'state/dwm-bar-gamemode.json'
            epp = root / 'sys/cpu0/cpufreq/energy_performance_preference'
            epp.parent.mkdir(parents=True)
            epp.write_text('balance_performance\n', encoding='utf-8')
            profile = {'value': 'balanced'}
            hypr_vals = {'animations:enabled': True}

            def crash_after_hypr(argv, env=None):
                if argv[:2] == ['powerprofilesctl', 'get']:
                    return types.SimpleNamespace(returncode=0, stdout=profile['value'] + '\n', stderr='')
                if argv[:2] == ['powerprofilesctl', 'set']:
                    profile['value'] = argv[2]
                    return types.SimpleNamespace(returncode=0, stdout='', stderr='')
                if argv[:3] == ['hyprctl', '-j', 'getoption']:
                    if argv[3] == 'animations:enabled':
                        return types.SimpleNamespace(returncode=0, stdout='{"bool": true}', stderr='')
                    return types.SimpleNamespace(returncode=1, stdout='', stderr='')
                if argv[:2] == ['hyprctl', 'eval']:
                    hypr_vals['animations:enabled'] = 'enabled = true' in argv[2]
                    # Simulate worker exiting right after applying Hyprland change before final write.
                    if 'enabled = false' in argv[2]:
                        raise SystemExit('simulated crash mid-enable')
                    return types.SimpleNamespace(returncode=0, stdout='ok\n', stderr='')
                return types.SimpleNamespace(returncode=0, stdout='', stderr='')

            env = {'HYPRLAND_INSTANCE_SIGNATURE': 'sig'}
            with patch.object(gamemode.shutil, 'which', side_effect=lambda n: f'/usr/bin/{n}'):
                with self.assertRaises(SystemExit):
                    gamemode.enable(
                        state_file=state_file,
                        run=crash_after_hypr,
                        env=env,
                        cpufreq_glob=str(root / 'sys/cpu*/cpufreq/energy_performance_preference'),
                    )
                self.assertEqual(profile['value'], 'performance')
                self.assertFalse(hypr_vals['animations:enabled'])
                self.assertTrue(state_file.exists())

                res = gamemode.disable(state_file=state_file, run=crash_after_hypr, env=env)
                self.assertFalse(res.get('restorePending', False))
                self.assertEqual(profile['value'], 'balanced')
                self.assertTrue(hypr_vals['animations:enabled'])
                self.assertEqual(epp.read_text(encoding='utf-8').strip(), 'balance_performance')
                self.assertFalse(state_file.exists())


if __name__ == '__main__':
    unittest.main()
