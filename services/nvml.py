"""Lightweight in-process NVML reader via ctypes, avoiding repeated nvidia-smi forks."""
import ctypes
from pathlib import Path
import re
import time

NVML_SUCCESS = 0
NVML_ERROR_UNINITIALIZED = 1
NVML_ERROR_INSUFFICIENT_SIZE = 7
NVML_TEMPERATURE_GPU = 0
NVML_CLOCK_GRAPHICS = 0
NVML_VALUE_NOT_AVAILABLE_U64 = 0xFFFFFFFFFFFFFFFF


class NvmlUtilization(ctypes.Structure):
    _fields_ = [('gpu', ctypes.c_uint), ('memory', ctypes.c_uint)]


class NvmlMemory(ctypes.Structure):
    _fields_ = [('total', ctypes.c_ulonglong), ('free', ctypes.c_ulonglong), ('used', ctypes.c_ulonglong)]


class NvmlProcessInfo(ctypes.Structure):
    _fields_ = [
        ('pid', ctypes.c_uint),
        ('usedGpuMemory', ctypes.c_ulonglong),
        ('gpuInstanceId', ctypes.c_uint),
        ('computeInstanceId', ctypes.c_uint),
    ]


class NvmlProcessUtilSample(ctypes.Structure):
    _fields_ = [
        ('pid', ctypes.c_uint),
        ('timeStamp', ctypes.c_ulonglong),
        ('smUtil', ctypes.c_uint),
        ('memUtil', ctypes.c_uint),
        ('encUtil', ctypes.c_uint),
        ('decUtil', ctypes.c_uint),
    ]


class NvmlClient:
    """Lazy NVML ctypes wrapper that never loads or initializes while the GPU is asleep."""

    def __init__(self, loader=ctypes.CDLL):
        self._loader = loader
        self._lib = None
        self._failed = False
        self._initialized = False
        self._handles = {}
        self._last_util_ts = 0

    def _ensure_ready(self):
        if self._failed:
            return None
        if self._lib is None:
            for name in ('libnvidia-ml.so.1', 'libnvidia-ml.so'):
                try:
                    self._lib = self._loader(name)
                    break
                except OSError:
                    self._lib = None
            if self._lib is None or not hasattr(self._lib, 'nvmlInit_v2'):
                self._failed = True
                return None
            self._configure(self._lib)
        if not self._initialized:
            if self._lib.nvmlInit_v2() != NVML_SUCCESS:
                self._failed = True
                return None
            self._initialized = True
        return self._lib

    @staticmethod
    def _configure(lib):
        c_void_p = ctypes.c_void_p
        c_uint = ctypes.c_uint
        lib.nvmlInit_v2.argtypes = []
        lib.nvmlInit_v2.restype = ctypes.c_int
        lib.nvmlDeviceGetHandleByPciBusId_v2.argtypes = [ctypes.c_char_p, ctypes.POINTER(c_void_p)]
        lib.nvmlDeviceGetHandleByPciBusId_v2.restype = ctypes.c_int
        lib.nvmlDeviceGetUtilizationRates.argtypes = [c_void_p, ctypes.POINTER(NvmlUtilization)]
        lib.nvmlDeviceGetUtilizationRates.restype = ctypes.c_int
        lib.nvmlDeviceGetTemperature.argtypes = [c_void_p, c_uint, ctypes.POINTER(c_uint)]
        lib.nvmlDeviceGetTemperature.restype = ctypes.c_int
        lib.nvmlDeviceGetName.argtypes = [c_void_p, ctypes.c_char_p, c_uint]
        lib.nvmlDeviceGetName.restype = ctypes.c_int
        lib.nvmlDeviceGetMemoryInfo.argtypes = [c_void_p, ctypes.POINTER(NvmlMemory)]
        lib.nvmlDeviceGetMemoryInfo.restype = ctypes.c_int
        for fn_name in ('nvmlDeviceGetPowerUsage', 'nvmlDeviceGetPowerManagementLimit'):
            if hasattr(lib, fn_name):
                fn = getattr(lib, fn_name)
                fn.argtypes = [c_void_p, ctypes.POINTER(c_uint)]
                fn.restype = ctypes.c_int
        if hasattr(lib, 'nvmlDeviceGetClockInfo'):
            lib.nvmlDeviceGetClockInfo.argtypes = [c_void_p, c_uint, ctypes.POINTER(c_uint)]
            lib.nvmlDeviceGetClockInfo.restype = ctypes.c_int
        for fn_name in ('nvmlDeviceGetGraphicsRunningProcesses_v3', 'nvmlDeviceGetComputeRunningProcesses_v3'):
            if hasattr(lib, fn_name):
                fn = getattr(lib, fn_name)
                fn.argtypes = [c_void_p, ctypes.POINTER(c_uint), ctypes.POINTER(NvmlProcessInfo)]
                fn.restype = ctypes.c_int
        if hasattr(lib, 'nvmlDeviceGetProcessUtilization'):
            lib.nvmlDeviceGetProcessUtilization.argtypes = [
                c_void_p,
                ctypes.POINTER(NvmlProcessUtilSample),
                ctypes.POINTER(c_uint),
                ctypes.c_ulonglong,
            ]
            lib.nvmlDeviceGetProcessUtilization.restype = ctypes.c_int

    def _get_handle(self, lib, pci_bus_id):
        handle = self._handles.get(pci_bus_id)
        if handle is not None:
            return handle
        out = ctypes.c_void_p()
        rc = lib.nvmlDeviceGetHandleByPciBusId_v2(pci_bus_id.encode('ascii', 'ignore'), ctypes.byref(out))
        if rc == NVML_ERROR_UNINITIALIZED:
            if lib.nvmlInit_v2() == NVML_SUCCESS:
                rc = lib.nvmlDeviceGetHandleByPciBusId_v2(pci_bus_id.encode('ascii', 'ignore'), ctypes.byref(out))
        if rc != NVML_SUCCESS or not out.value:
            return None
        self._handles[pci_bus_id] = out
        return out

    def _read_util_temp(self, lib, pci_bus_id, handle):
        util = NvmlUtilization()
        temp = ctypes.c_uint()
        rc_u = lib.nvmlDeviceGetUtilizationRates(handle, ctypes.byref(util))
        if rc_u == NVML_ERROR_UNINITIALIZED:
            self._handles.pop(pci_bus_id, None)
            self._initialized = False
            lib = self._ensure_ready()
            if lib is None:
                return None, None
            handle = self._get_handle(lib, pci_bus_id)
            if handle is None:
                return None, None
            rc_u = lib.nvmlDeviceGetUtilizationRates(handle, ctypes.byref(util))
        rc_t = lib.nvmlDeviceGetTemperature(handle, NVML_TEMPERATURE_GPU, ctypes.byref(temp))
        gpu = int(util.gpu) if rc_u == NVML_SUCCESS and 0 <= util.gpu <= 100 else -1
        temp_c = int(temp.value) if rc_t == NVML_SUCCESS and 0 <= temp.value <= 150 else -1
        if gpu < 0 and temp_c < 0:
            self._handles.pop(pci_bus_id, None)
            return None, None
        return gpu, temp_c

    def read_fast(self, pci_bus_id):
        lib = self._ensure_ready()
        if lib is None:
            return None
        handle = self._get_handle(lib, pci_bus_id)
        if handle is None:
            return None
        gpu, temp_c = self._read_util_temp(lib, pci_bus_id, handle)
        if gpu is None:
            return None
        return {'available': True, 'gpu': gpu, 'temperature': temp_c}

    def _read_running_procs(self, fn, handle):
        count = ctypes.c_uint(32)
        buf = (NvmlProcessInfo * 32)()
        rc = fn(handle, ctypes.byref(count), buf)
        if rc == NVML_ERROR_INSUFFICIENT_SIZE and 0 < count.value <= 512:
            buf = (NvmlProcessInfo * count.value)()
            rc = fn(handle, ctypes.byref(count), buf)
        if rc != NVML_SUCCESS:
            return []
        out = []
        for idx in range(min(int(count.value), len(buf))):
            item = buf[idx]
            if item.pid <= 0:
                continue
            mem = 0 if item.usedGpuMemory == NVML_VALUE_NOT_AVAILABLE_U64 else round(item.usedGpuMemory / 1048576)
            out.append((int(item.pid), max(0, mem)))
        return out

    def _read_proc_utils(self, lib, handle):
        if not hasattr(lib, 'nvmlDeviceGetProcessUtilization'):
            return {}
        since = self._last_util_ts
        if since == 0:
            since = max(0, int(time.time() * 1_000_000) - 2_000_000)
        count = ctypes.c_uint(64)
        buf = (NvmlProcessUtilSample * 64)()
        rc = lib.nvmlDeviceGetProcessUtilization(handle, buf, ctypes.byref(count), ctypes.c_ulonglong(since))
        if rc == NVML_ERROR_INSUFFICIENT_SIZE and 0 < count.value <= 512:
            buf = (NvmlProcessUtilSample * count.value)()
            rc = lib.nvmlDeviceGetProcessUtilization(handle, buf, ctypes.byref(count), ctypes.c_ulonglong(since))
        if rc != NVML_SUCCESS:
            return {}
        utils = {}
        newest = since
        for idx in range(min(int(count.value), len(buf))):
            sample = buf[idx]
            if sample.timeStamp > newest:
                newest = int(sample.timeStamp)
            if sample.pid > 0 and 0 <= sample.smUtil <= 100:
                utils[int(sample.pid)] = int(sample.smUtil)
        if newest > self._last_util_ts:
            self._last_util_ts = newest
        return utils

    @staticmethod
    def _proc_name(pid, proc):
        try:
            text = (proc / f'{pid}/comm').read_text(encoding='utf-8').strip()
            if text:
                return re.sub(r'[\x00-\x1f]+', ' ', text)[:40]
        except OSError:
            pass
        return str(pid)

    def read_details(self, pci_bus_id, proc=Path('/proc')):
        lib = self._ensure_ready()
        if lib is None:
            return None
        handle = self._get_handle(lib, pci_bus_id)
        if handle is None:
            return None
        gpu, temp_c = self._read_util_temp(lib, pci_bus_id, handle)
        if gpu is None:
            return None

        name_buf = ctypes.create_string_buffer(96)
        gpu_name = ''
        if lib.nvmlDeviceGetName(handle, name_buf, ctypes.c_uint(96)) == NVML_SUCCESS:
            gpu_name = re.sub(r'\s+', ' ', name_buf.value.decode('utf-8', 'ignore')).strip()[:64]

        mem = NvmlMemory()
        vram_used = vram_total = -1
        if lib.nvmlDeviceGetMemoryInfo(handle, ctypes.byref(mem)) == NVML_SUCCESS and mem.total > 0:
            vram_used = round(mem.used / 1048576)
            vram_total = round(mem.total / 1048576)

        power_w = power_limit_w = -1.0
        val = ctypes.c_uint()
        if hasattr(lib, 'nvmlDeviceGetPowerUsage') and lib.nvmlDeviceGetPowerUsage(handle, ctypes.byref(val)) == NVML_SUCCESS:
            power_w = round(val.value / 1000.0, 1)
        if hasattr(lib, 'nvmlDeviceGetPowerManagementLimit') and lib.nvmlDeviceGetPowerManagementLimit(handle, ctypes.byref(val)) == NVML_SUCCESS:
            power_limit_w = round(val.value / 1000.0, 1)

        clock_mhz = -1
        if hasattr(lib, 'nvmlDeviceGetClockInfo') and lib.nvmlDeviceGetClockInfo(handle, NVML_CLOCK_GRAPHICS, ctypes.byref(val)) == NVML_SUCCESS:
            clock_mhz = int(val.value)

        by_pid = {}
        if hasattr(lib, 'nvmlDeviceGetGraphicsRunningProcesses_v3'):
            for pid, vram in self._read_running_procs(lib.nvmlDeviceGetGraphicsRunningProcesses_v3, handle):
                by_pid[pid] = {'type': 'G', 'vram': vram}
        if hasattr(lib, 'nvmlDeviceGetComputeRunningProcesses_v3'):
            for pid, vram in self._read_running_procs(lib.nvmlDeviceGetComputeRunningProcesses_v3, handle):
                entry = by_pid.get(pid)
                if entry is None:
                    by_pid[pid] = {'type': 'C', 'vram': vram}
                else:
                    entry['type'] = 'C+G'
                    entry['vram'] = max(entry['vram'], vram)

        proc_utils = self._read_proc_utils(lib, handle)
        grouped = {}
        for pid, info in by_pid.items():
            app_name = self._proc_name(pid, proc)
            sm = proc_utils.get(pid, 0)
            bucket = grouped.get(app_name)
            if bucket is None:
                grouped[app_name] = {'name': app_name, 'pid': pid, 'count': 1, 'type': info['type'], 'gpu': sm, 'vramMb': info['vram']}
            else:
                bucket['count'] += 1
                bucket['gpu'] = min(100, bucket['gpu'] + sm)
                bucket['vramMb'] += info['vram']
                if info['type'] != bucket['type']:
                    bucket['type'] = 'C+G'

        procs = sorted(grouped.values(), key=lambda item: (-item['vramMb'], -item['gpu'], item['name']))[:8]
        return {
            'available': True,
            'name': gpu_name,
            'gpu': gpu,
            'temperature': temp_c,
            'vramUsedMb': vram_used,
            'vramTotalMb': vram_total,
            'powerW': power_w,
            'powerLimitW': power_limit_w,
            'clockMhz': clock_mhz,
            'processes': procs,
        }


_DEFAULT_CLIENT = None


def _default_client():
    global _DEFAULT_CLIENT
    if _DEFAULT_CLIENT is None:
        _DEFAULT_CLIENT = NvmlClient()
    return _DEFAULT_CLIENT


def read_gpu(pci_bus_id):
    return _default_client().read_fast(pci_bus_id)


def read_gpu_details(pci_bus_id, proc=Path('/proc')):
    return _default_client().read_details(pci_bus_id, proc)
