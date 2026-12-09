import ctypes
import importlib.util
from pathlib import Path
import tempfile
import unittest

spec = importlib.util.spec_from_file_location('nvml', Path(__file__).resolve().parents[1] / 'services/nvml.py')
nvml = importlib.util.module_from_spec(spec)
spec.loader.exec_module(nvml)


class FakeNvmlLib:
    def __init__(self, proc_names=None):
        self.init_calls = 0
        self.proc_names = proc_names or {}
        for attr in dir(self):
            if attr.startswith('_nvml'):
                fn = getattr(self, attr)
                setattr(self, attr[1:], (lambda f: (lambda *a: f(*a)))(fn))

    def _nvmlInit_v2(self):
        self.init_calls += 1
        return nvml.NVML_SUCCESS

    def _nvmlDeviceGetHandleByPciBusId_v2(self, bus_id, out_ptr):
        ctypes.cast(out_ptr, ctypes.POINTER(ctypes.c_void_p))[0] = 0x1234
        return nvml.NVML_SUCCESS

    def _nvmlDeviceGetUtilizationRates(self, handle, out_util):
        struct_ptr = ctypes.cast(out_util, ctypes.POINTER(nvml.NvmlUtilization))
        struct_ptr.contents.gpu = 37
        struct_ptr.contents.memory = 19
        return nvml.NVML_SUCCESS

    def _nvmlDeviceGetTemperature(self, handle, sensor, out_temp):
        ctypes.cast(out_temp, ctypes.POINTER(ctypes.c_uint))[0] = 51
        return nvml.NVML_SUCCESS

    def _nvmlDeviceGetName(self, handle, buf, size):
        text = b'NVIDIA GeForce RTX 4050\x00'
        ctypes.memmove(buf, text, len(text))
        return nvml.NVML_SUCCESS

    def _nvmlDeviceGetMemoryInfo(self, handle, out_mem):
        ptr = ctypes.cast(out_mem, ctypes.POINTER(nvml.NvmlMemory))
        ptr.contents.total = 6144 * 1048576
        ptr.contents.used = 1024 * 1048576
        ptr.contents.free = 5120 * 1048576
        return nvml.NVML_SUCCESS

    def _nvmlDeviceGetPowerUsage(self, handle, out_mw):
        ctypes.cast(out_mw, ctypes.POINTER(ctypes.c_uint))[0] = 18450
        return nvml.NVML_SUCCESS

    def _nvmlDeviceGetPowerManagementLimit(self, handle, out_mw):
        ctypes.cast(out_mw, ctypes.POINTER(ctypes.c_uint))[0] = 75000
        return nvml.NVML_SUCCESS

    def _nvmlDeviceGetClockInfo(self, handle, clock_type, out_mhz):
        ctypes.cast(out_mhz, ctypes.POINTER(ctypes.c_uint))[0] = 1545
        return nvml.NVML_SUCCESS

    def _nvmlDeviceGetGraphicsRunningProcesses_v3(self, handle, count_ptr, buf_ptr):
        ctypes.cast(count_ptr, ctypes.POINTER(ctypes.c_uint))[0] = 2
        buf_ptr[0].pid = 1001
        buf_ptr[0].usedGpuMemory = 300 * 1048576
        buf_ptr[1].pid = 1002
        buf_ptr[1].usedGpuMemory = nvml.NVML_VALUE_NOT_AVAILABLE_U64
        return nvml.NVML_SUCCESS

    def _nvmlDeviceGetComputeRunningProcesses_v3(self, handle, count_ptr, buf_ptr):
        ctypes.cast(count_ptr, ctypes.POINTER(ctypes.c_uint))[0] = 1
        buf_ptr[0].pid = 1001
        buf_ptr[0].usedGpuMemory = 300 * 1048576
        return nvml.NVML_SUCCESS

    def _nvmlDeviceGetProcessUtilization(self, handle, buf_ptr, count_ptr, since):
        base = since.value if hasattr(since, 'value') else since
        ctypes.cast(count_ptr, ctypes.POINTER(ctypes.c_uint))[0] = 1
        buf_ptr[0].pid = 1001
        buf_ptr[0].timeStamp = base + 1000
        buf_ptr[0].smUtil = 22
        return nvml.NVML_SUCCESS


class NvmlTests(unittest.TestCase):
    def test_nvml_missing_library_fails_closed_gracefully(self):
        def failing_loader(_name):
            raise OSError('missing')

        client = nvml.NvmlClient(loader=failing_loader)
        self.assertIsNone(client.read_fast('0000:01:00.0'))
        self.assertIsNone(client.read_details('0000:01:00.0'))

    def test_nvml_reads_fast_and_details_with_process_merge(self):
        fake = FakeNvmlLib()
        client = nvml.NvmlClient(loader=lambda _name: fake)
        fast = client.read_fast('0000:01:00.0')
        self.assertEqual(fast, {'available': True, 'gpu': 37, 'temperature': 51})
        self.assertEqual(fake.init_calls, 1)

        with tempfile.TemporaryDirectory(prefix='dwm-nvml-') as directory:
            proc = Path(directory)
            for pid, comm in ((1001, 'gamescope'), (1002, 'Hyprland')):
                (proc / str(pid)).mkdir()
                (proc / f'{pid}/comm').write_text(comm + '\n', encoding='utf-8')
            details = client.read_details('0000:01:00.0', proc=proc)
            self.assertEqual(details['name'], 'NVIDIA GeForce RTX 4050')
            self.assertEqual(details['gpu'], 37)
            self.assertEqual(details['temperature'], 51)
            self.assertEqual(details['vramUsedMb'], 1024)
            self.assertEqual(details['vramTotalMb'], 6144)
            self.assertEqual(details['powerW'], 18.4)
            self.assertEqual(details['powerLimitW'], 75.0)
            self.assertEqual(details['clockMhz'], 1545)
            self.assertEqual(details['processes'][0]['name'], 'gamescope')
            self.assertEqual(details['processes'][0]['type'], 'C+G')
            self.assertEqual(details['processes'][0]['vramMb'], 300)
            self.assertEqual(details['processes'][0]['gpu'], 22)
            # NVML_VALUE_NOT_AVAILABLE_U64 must be mapped cleanly to 0 MB.
            self.assertEqual(details['processes'][1]['name'], 'Hyprland')
            self.assertEqual(details['processes'][1]['vramMb'], 0)


if __name__ == '__main__':
    unittest.main()
