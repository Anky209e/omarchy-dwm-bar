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
                'animations:enabled': 1,
                'decoration:blur:enabled': 1,
                'decoration:shadow:enabled': 1,
                'decoration:dim_inactive': 1,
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
                    return types.SimpleNamespace(returncode=0, stdout=f'{{"int": {hypr_vals[key]}}}', stderr='')
                if argv[:2] == ['hyprctl', '--batch']:
                    for part in argv[2].split(';'):
                        tokens = part.strip().split()
                        if len(tokens) == 3 and tokens[0] == 'keyword':
                            hypr_vals[tokens[1]] = int(tokens[2])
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
                self.assertTrue(all(v == 0 for v in hypr_vals.values()))
                for epp in epp_files:
                    self.assertEqual(epp.read_text(encoding='utf-8').strip(), 'performance')

                # Calling enable again when already active must preserve the original baseline.
                again = gamemode.enable(state_file=state_file, run=fake_run, env=env, cpufreq_glob=cpufreq_glob)
                self.assertEqual(again['active'], True)

                disabled = gamemode.disable(state_file=state_file, run=fake_run, env=env)
                self.assertEqual(disabled['active'], False)
                self.assertEqual(current_profile['value'], 'balanced')
                self.assertTrue(all(v == 1 for v in hypr_vals.values()))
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
                self.assertTrue(res['active'] is True)
            self.assertEqual(target.read_text(encoding='utf-8'), '{"active": false}\n')


if __name__ == '__main__':
    unittest.main()
