import importlib.util
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch

spec = importlib.util.spec_from_file_location('telemetry', Path(__file__).resolve().parents[1] / 'services/telemetry.py')
telemetry = importlib.util.module_from_spec(spec)
spec.loader.exec_module(telemetry)


class TelemetryTests(unittest.TestCase):
    def test_bad_sensor_values_fail_closed(self):
        self.assertEqual(telemetry.parse_gpu('28, 48\n'), {'available': True, 'gpu': 28, 'temperature': 48})
        self.assertEqual(telemetry.parse_gpu('0, 44.96\n'), {'available': True, 'gpu': 0, 'temperature': 45})
        self.assertEqual(telemetry.parse_gpu('28.6, 48.4\n'), {'available': True, 'gpu': 29, 'temperature': 48})
        self.assertEqual(telemetry.parse_gpu('[N/A], 44.96\n'), {'available': True, 'gpu': -1, 'temperature': 45})
        self.assertEqual(telemetry.parse_gpu('35, [Not Supported]\n'), {'available': True, 'gpu': 35, 'temperature': -1})
        for raw in ['101, 48', '28, 151', 'N/A, N/A', '[N/A], [N/A]', '<img src=x>', '28, -1']:
            self.assertEqual(telemetry.parse_gpu(raw), {'available': False})

    def test_cpu_guest_time_is_not_counted_twice(self):
        with tempfile.TemporaryDirectory(prefix='dwm-proc-test-') as directory:
            proc = Path(directory)
            (proc / 'stat').write_text('cpu 100 0 100 800 0 0 0 0 50 0\n')
            (proc / 'meminfo').write_text('MemTotal: 1000 kB\nMemAvailable: 250 kB\n')
            self.assertEqual(telemetry.cpu_memory(proc), {'total': 1000, 'idle': 800, 'ram': 75})

    def test_parse_gpu_details_handles_decimals_and_na(self):
        parsed = telemetry.parse_gpu_details('NVIDIA GeForce RTX 4050 Laptop GPU, 64, 37.97, 733, 6141, 4.58, [N/A], 285')
        self.assertEqual(parsed, {
            'available': True,
            'name': 'NVIDIA GeForce RTX 4050 Laptop GPU',
            'gpu': 64,
            'temperature': 38,
            'vramUsedMb': 733,
            'vramTotalMb': 6141,
            'powerW': 4.6,
            'powerLimitW': -1.0,
            'clockMhz': 285,
        })
        self.assertEqual(telemetry.parse_gpu_details('bad'), {'available': False})

    def test_cpu_details_computes_per_core_and_grouped_processes(self):
        with tempfile.TemporaryDirectory(prefix='dwm-details-test-') as directory:
            root = Path(directory)
            proc = root / 'proc'
            sysfs = root / 'sys'
            proc.mkdir()
            (sysfs / 'devices/system/cpu/cpufreq/policy0').mkdir(parents=True)
            (sysfs / 'devices/system/cpu/cpufreq/policy0/scaling_cur_freq').write_text('3200000\n')
            (sysfs / 'class/hwmon/hwmon0').mkdir(parents=True)
            (sysfs / 'class/hwmon/hwmon0/name').write_text('coretemp\n')
            (sysfs / 'class/hwmon/hwmon0/temp1_input').write_text('49000\n')
            (proc / 'loadavg').write_text('0.50 0.40 0.30 1/200 99\n')
            (proc / 'net').mkdir()
            (proc / 'net/dev').write_text(
                'Inter-|   Receive                                                |  Transmit\n'
                ' face |bytes    packets errs drop fifo frame compressed multicast|bytes    packets\n'
                '    lo: 9999999 0 0 0 0 0 0 0 9999999 0\n'
                ' wlan0: 10000 10 0 0 0 0 0 0 2000 5\n'
            )
            (proc / 'meminfo').write_text(
                'MemTotal: 1000000 kB\nMemAvailable: 400000 kB\nActive(anon): 300000 kB\n'
                'Inactive(anon): 100000 kB\nBuffers: 50000 kB\nCached: 150000 kB\n'
                'SReclaimable: 0 kB\nSwapTotal: 200000 kB\nSwapFree: 150000 kB\n'
            )
            (proc / 'stat').write_text(
                'cpu 100 0 100 800 0 0 0 0 0 0\n'
                'cpu0 60 0 40 400 0 0 0 0 0 0\n'
                'cpu1 40 0 60 400 0 0 0 0 0 0\n'
            )
            for pid, comm, utime, pages in ((101, 'chromium (tab)', 20, 1000), (102, 'chromium (tab)', 10, 500), (201, 'worker', 5, 200)):
                pdir = proc / str(pid)
                pdir.mkdir()
                (pdir / 'comm').write_text(comm + '\n')
                (pdir / 'stat').write_text(f'{pid} ({comm}) S 1 1 1 0 -1 0 0 0 0 0 {utime} 0 0 0 20 0 1 0 0 0 0\n')
                (pdir / 'statm').write_text(f'{pages} {pages} 0 0 0 0 0\n')

            with patch.object(telemetry.time, 'monotonic', side_effect=[10.0, 12.0]):
                _, state = telemetry.cpu_details(None, proc=proc, sysfs=sysfs, mount=root)

                (proc / 'stat').write_text(
                    'cpu 200 0 200 1000 0 0 0 0 0 0\n'
                    'cpu0 140 0 60 450 0 0 0 0 0 0\n'
                    'cpu1 60 0 140 550 0 0 0 0 0 0\n'
                )
                (proc / 'net/dev').write_text(
                    'Inter-|   Receive                                                |  Transmit\n'
                    ' face |bytes    packets errs drop fifo frame compressed multicast|bytes    packets\n'
                    '    lo: 11111111 0 0 0 0 0 0 0 11111111 0\n'
                    ' wlan0: 14096 15 0 0 0 0 0 0 3024 8\n'
                )
                (proc / '101/stat').write_text('101 (chromium (tab)) S 1 1 1 0 -1 0 0 0 0 0 120 0 0 0 20 0 1 0 0 0 0\n')
                (proc / '102/stat').write_text('102 (chromium (tab)) S 1 1 1 0 -1 0 0 0 0 0 60 0 0 0 20 0 1 0 0 0 0\n')
                (proc / '201/stat').write_text('201 (worker) S 1 1 1 0 -1 0 0 0 0 0 25 0 0 0 20 0 1 0 0 0 0\n')

                details, _ = telemetry.cpu_details(state, proc=proc, sysfs=sysfs, mount=root)
            self.assertEqual(details['cpu'], 50)
            self.assertEqual(details['cores'], [67, 40])
            self.assertEqual(details['freqAvgMhz'], 3200)
            self.assertEqual(details['cpuTemp'], 49)
            self.assertEqual(details['memAppsKb'], 400000)
            self.assertEqual(details['swapUsedKb'], 50000)
            self.assertEqual(details['netRxBps'], 2048)
            self.assertEqual(details['netTxBps'], 512)
            self.assertGreater(details['diskTotalGb'], 0)
            self.assertEqual(details['topCpu'][0]['name'], 'chromium (tab)')
            self.assertEqual(details['topCpu'][0]['count'], 2)
            self.assertEqual(details['topCpu'][0]['cpu'], 37.5)
            self.assertEqual([c['pid'] for c in details['topCpu'][0]['children']], [101, 102])
            self.assertEqual(details['topRam'][0]['name'], 'chromium (tab)')


if __name__ == '__main__':
    unittest.main()
