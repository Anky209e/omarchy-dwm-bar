"""Read one stable PCI GPU, without opening devices or changing permissions."""
from pathlib import Path
import re
import shutil
import nvml
from telemetry import parse_gpu, parse_gpu_details, query

DEFAULT_SYSROOT = Path('/sys/bus/pci/devices')

VENDORS = {'0x10de':'NVIDIA', '0x1002':'AMD', '0x8086':'Intel'}

def devices(sysroot=Path('/sys/bus/pci/devices')):
    result=[]
    try: entries=sorted(sysroot.iterdir())
    except OSError: return result
    for entry in entries:
        try:
            vendor=(entry/'vendor').read_text().strip().lower()
            if vendor not in VENDORS or not (entry/'class').read_text().strip().startswith('0x03'):continue
            result.append((entry,vendor))
        except OSError:continue
    # Preserve the user's discrete GPU reading on hybrid laptops, even asleep.
    return sorted(result,key=lambda pair:({'0x10de':0,'0x1002':1,'0x8086':2}[pair[1]],pair[0].name))

def power(device):
    try: value=(device/'power/runtime_status').read_text().strip()
    except OSError:return 'unknown'
    if value in ('suspended','suspending'):return 'sleep'
    # 'unsupported' means runtime PM is disabled for the device, so it stays powered on.
    return 'active' if value in ('active','unsupported','resuming') else 'unknown'

def temperature(device):
    files=sorted((device/'hwmon').glob('hwmon*/temp*_input'),key=lambda p:(p.parent.name,len(p.name),p.name))
    for file in files:
        if not file.name[4:-6].isdigit():continue
        try:
            value=int(file.read_text().strip())/1000
            if 0<=value<=150:return round(value)
        except (OSError,ValueError):pass
    return -1

def read_gpu(sleep_aware=True,sysroot=Path('/sys/bus/pci/devices')):
    found=devices(sysroot)
    if not found:return {'available':False,'status':'missing'}
    device,vendor=found[0]
    base={'vendor':VENDORS[vendor],'device':device.name,'gpu':-1,'temperature':-1}
    state=power(device)
    if sleep_aware and state in ('sleep','unknown'):return dict(base,available=False,status=state)
    if vendor=='0x10de':
        if sysroot == DEFAULT_SYSROOT:
            nvml_fast = nvml.read_gpu(device.name)
            if nvml_fast and nvml_fast.get('available'):
                return dict(base | nvml_fast, status='ok')
        # Address the same PCI device whose power state was checked, not index 0.
        raw=query(['nvidia-smi','--query-gpu=utilization.gpu,temperature.gpu','--format=csv,noheader,nounits','-i',device.name])
        sample=parse_gpu(raw)
        if sample.get('available'):
            return dict(base | sample,status='ok')
        if shutil.which('nvidia-smi') is None:
            temp=temperature(device)
            if temp>=0:return dict(base | {'temperature':temp},available=True,status='ok')
            return dict(base,available=False,status='missing')
        return dict(base | sample,status='error')
    busy=-1
    if vendor=='0x1002':
        try:
            value=int((device/'gpu_busy_percent').read_text().strip())
            if 0<=value<=100:busy=value
        except (OSError,ValueError):pass
    temp=temperature(device)
    return dict(base | {'gpu':busy,'temperature':temp},available=busy>=0 or temp>=0,status='ok' if busy>=0 or temp>=0 else 'missing')


def _pid_name(pid, fallback, proc=Path('/proc')):
    try:
        text = (proc / str(pid) / 'comm').read_text().strip()
        if text:
            return re.sub(r'[\x00-\x1f]+', ' ', text)[:40]
    except OSError:
        pass
    name = Path(fallback).name if fallback else str(pid)
    return re.sub(r'[\x00-\x1f]+', ' ', name).strip()[:40] or str(pid)


def parse_nvidia_pmon(raw, proc=Path('/proc')):
    """Parse `nvidia-smi pmon -c 1 -s um` rows into grouped process usage."""
    if not isinstance(raw, str) or not raw.strip():
        return []
    cols_map = {'pid': 1, 'type': 2, 'sm': 3, 'fb': 9, 'command': 11}
    grouped = {}
    for line in raw.splitlines():
        stripped = line.strip()
        if not stripped:
            continue
        if stripped.startswith('#'):
            headers = stripped.lstrip('#').split()
            if 'pid' in headers and 'command' in headers:
                cols_map = {name: idx for idx, name in enumerate(headers)}
            continue
        cols = stripped.split()
        pid_idx = cols_map.get('pid', 1)
        cmd_idx = cols_map.get('command', 11)
        if len(cols) <= cmd_idx or not cols[pid_idx].isdigit():
            continue
        pid = int(cols[pid_idx])
        type_col = cols[cols_map['type']] if cols_map.get('type', 2) < len(cols) else '-'
        kind = type_col if type_col in ('C', 'G', 'C+G') else ''
        sm_col = cols[cols_map['sm']] if 'sm' in cols_map and cols_map['sm'] < len(cols) else '-'
        fb_col = cols[cols_map['fb']] if 'fb' in cols_map and cols_map['fb'] < len(cols) else '-'
        sm = int(sm_col) if sm_col.isdigit() else 0
        fb = int(fb_col) if fb_col.isdigit() else 0
        cmd = ' '.join(cols[cmd_idx:])
        if cmd == '-':
            continue
        name = _pid_name(pid, cmd, proc)
        bucket = grouped.get(name)
        if bucket is None:
            grouped[name] = {'name': name, 'pid': pid, 'count': 1, 'type': kind, 'gpu': min(100, sm), 'vramMb': fb}
        else:
            bucket['count'] += 1
            bucket['gpu'] = min(100, bucket['gpu'] + sm)
            bucket['vramMb'] += fb
    return sorted(grouped.values(), key=lambda item: (-item['vramMb'], -item['gpu'], item['name']))[:8]


def parse_nvidia_compute_apps(raw, proc=Path('/proc')):
    """Fallback parser for `nvidia-smi --query-compute-apps=pid,process_name,used_gpu_memory`."""
    if not isinstance(raw, str) or not raw.strip():
        return []
    grouped = {}
    for line in raw.splitlines():
        parts = [token.strip() for token in line.split(',')]
        if len(parts) < 3 or not parts[0].isdigit():
            continue
        pid = int(parts[0])
        vram = int(round(float(parts[2]))) if re.fullmatch(r'\d+(?:\.\d+)?', parts[2]) else 0
        name = _pid_name(pid, parts[1], proc)
        bucket = grouped.get(name)
        if bucket is None:
            grouped[name] = {'name': name, 'pid': pid, 'count': 1, 'type': 'C', 'gpu': 0, 'vramMb': vram}
        else:
            bucket['count'] += 1
            bucket['vramMb'] += vram
    return sorted(grouped.values(), key=lambda item: (-item['vramMb'], item['name']))[:8]


def read_gpu_details(sleep_aware=True, sysroot=Path('/sys/bus/pci/devices'), proc=Path('/proc')):
    """Extended GPU breakdown for the interactive Stats panel; respects runtime power state."""
    found = devices(sysroot)
    if not found:
        return {'available': False, 'status': 'missing', 'processes': []}
    device, vendor = found[0]
    base = {'vendor': VENDORS[vendor], 'device': device.name, 'name': '', 'gpu': -1, 'temperature': -1, 'vramUsedMb': -1, 'vramTotalMb': -1, 'powerW': -1.0, 'powerLimitW': -1.0, 'clockMhz': -1, 'processes': []}
    state = power(device)
    if sleep_aware and state in ('sleep', 'unknown'):
        return dict(base, available=False, status=state)
    if vendor == '0x10de':
        if sysroot == DEFAULT_SYSROOT:
            nvml_details = nvml.read_gpu_details(device.name, proc)
            if nvml_details and nvml_details.get('available'):
                return dict(base | nvml_details, status='ok')
        raw = query(['nvidia-smi', '--query-gpu=name,utilization.gpu,temperature.gpu,memory.used,memory.total,power.draw,power.limit,clocks.current.graphics', '--format=csv,noheader,nounits', '-i', device.name])
        sample = parse_gpu_details(raw)
        if sample.get('available'):
            pmon_raw = query(['nvidia-smi', 'pmon', '-c', '1', '-s', 'um', '-i', device.name])
            procs = parse_nvidia_pmon(pmon_raw, proc)
            if not procs:
                apps_raw = query(['nvidia-smi', '--query-compute-apps=pid,process_name,used_gpu_memory', '--format=csv,noheader,nounits', '-i', device.name])
                procs = parse_nvidia_compute_apps(apps_raw, proc)
            return dict(base | sample, status='ok', processes=procs)
        if shutil.which('nvidia-smi') is None:
            temp = temperature(device)
            if temp >= 0:
                return dict(base | {'temperature': temp}, available=True, status='ok')
            return dict(base, available=False, status='missing')
        return dict(base, available=False, status='error')
    busy = -1
    if vendor == '0x1002':
        try:
            value = int((device / 'gpu_busy_percent').read_text().strip())
            if 0 <= value <= 100:
                busy = value
        except (OSError, ValueError):
            pass
    vram_used = vram_total = -1
    for key, target in (('mem_info_vram_used', 'used'), ('mem_info_vram_total', 'total')):
        try:
            mb = int((device / key).read_text().strip()) // (1024 * 1024)
            if mb >= 0:
                if target == 'used':
                    vram_used = mb
                else:
                    vram_total = mb
        except (OSError, ValueError):
            pass
    temp = temperature(device)
    avail = busy >= 0 or temp >= 0 or vram_total >= 0
    return dict(base, gpu=busy, temperature=temp, vramUsedMb=vram_used, vramTotalMb=vram_total, available=avail, status='ok' if avail else 'missing')
