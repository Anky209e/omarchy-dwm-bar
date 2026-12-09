"""Bounded local CPU, memory and GPU reads."""
import json
import os
from pathlib import Path
import re
import subprocess
import sys
import time


def query(command):
    try:
        result = subprocess.run(command, capture_output=True, text=True, timeout=2)
        return result.stdout[:262144] if result.returncode == 0 else ''
    except (OSError, subprocess.TimeoutExpired):
        return ''


def cpu_memory(proc=Path('/proc')):
    fields = (proc / 'stat').read_text().splitlines()[0].split()[1:9]
    times = [int(value) for value in fields]
    if len(times) != 8 or any(value < 0 for value in times):
        raise ValueError('Invalid CPU counters')
    memory = {}
    for line in (proc / 'meminfo').read_text().splitlines():
        key, _, value = line.partition(':')
        if key in ('MemTotal', 'MemAvailable'):
            memory[key] = int(value.split()[0])
    total, available = memory['MemTotal'], memory['MemAvailable']
    if total <= 0 or available < 0 or available > total:
        raise ValueError('Invalid memory counters')
    # Guest CPU counters are already included in user and nice.
    return {'total': sum(times), 'idle': times[3] + times[4], 'ram': round(100 * (1 - available / total))}


def hardware(snapshot=False):
    first = cpu_memory()
    if not snapshot:
        return first
    time.sleep(0.2)
    result = cpu_memory()
    delta = result['total'] - first['total']
    result['cpu'] = max(0, min(100, round(100 * (1 - (result['idle'] - first['idle']) / delta)))) if delta > 0 else None
    return result


def _parse_gpu_metric(token, maximum):
    value = token.strip()
    if re.fullmatch(r'\[(?:n/a|not supported)\]', value, re.IGNORECASE):
        return -1
    if not re.fullmatch(r'\d{1,3}(?:\.\d+)?', value):
        return None
    number = round(float(value))
    return number if 0 <= number <= maximum else None


def parse_gpu(raw):
    if not isinstance(raw, str):
        return {'available': False}
    parts = raw.split(',')
    if len(parts) != 2:
        return {'available': False}
    load = _parse_gpu_metric(parts[0], 100)
    temperature = _parse_gpu_metric(parts[1], 150)
    if load is None or temperature is None or (load < 0 and temperature < 0):
        return {'available': False}
    return {'available': True, 'gpu': load, 'temperature': temperature}


def parse_gpu_details(raw):
    """Parse extended NVIDIA status CSV: name, load%, tempC, vramUsed, vramTotal, powerW, powerLimitW, clockMHz."""
    if not isinstance(raw, str):
        return {'available': False}
    parts = [token.strip() for token in raw.split(',')]
    if len(parts) < 8:
        return {'available': False}
    name = re.sub(r'\s+', ' ', parts[0])[:64]
    load = _parse_gpu_metric(parts[1], 100)
    temperature = _parse_gpu_metric(parts[2], 150)
    vram_used = _parse_float_metric(parts[3], 1048576)
    vram_total = _parse_float_metric(parts[4], 1048576)
    power_draw = _parse_float_metric(parts[5], 2000, allow_decimal=True)
    power_limit = _parse_float_metric(parts[6], 2000, allow_decimal=True)
    clock_mhz = _parse_float_metric(parts[7], 10000)
    if load is None or temperature is None or (load < 0 and temperature < 0):
        return {'available': False}
    return {
        'available': True,
        'name': name,
        'gpu': load,
        'temperature': temperature,
        'vramUsedMb': -1 if vram_used is None else round(vram_used),
        'vramTotalMb': -1 if vram_total is None else round(vram_total),
        'powerW': -1.0 if power_draw is None else round(power_draw, 1),
        'powerLimitW': -1.0 if power_limit is None else round(power_limit, 1),
        'clockMhz': -1 if clock_mhz is None else round(clock_mhz),
    }


def _parse_float_metric(token, maximum, allow_decimal=False):
    value = token.strip()
    if re.fullmatch(r'\[(?:n/a|not supported)\]', value, re.IGNORECASE):
        return None
    if not re.fullmatch(r'\d{1,7}(?:\.\d+)?', value):
        return None
    number = float(value)
    if not (0 <= number <= maximum):
        return None
    return number if allow_decimal else round(number)


def _cpu_freq_mhz(sysfs=Path('/sys')):
    freqs = []
    for path in sorted((sysfs / 'devices/system/cpu/cpufreq').glob('policy*/scaling_cur_freq'))[:256]:
        try:
            khz = int(path.read_text().strip())
            if 100000 <= khz <= 12000000:
                freqs.append(khz // 1000)
        except (OSError, ValueError):
            pass
    if not freqs:
        return -1, -1
    return round(sum(freqs) / len(freqs)), max(freqs)


def _cpu_temp(sysfs=Path('/sys')):
    preferred = ('coretemp', 'k10temp', 'zenpower', 'cpu_thermal', 'acpitz')
    candidates = []
    try:
        hwmons = sorted((sysfs / 'class/hwmon').iterdir())
    except OSError:
        return -1
    for hwmon in hwmons:
        try:
            name = (hwmon / 'name').read_text().strip().lower()
        except OSError:
            continue
        if name not in preferred:
            continue
        files = sorted(hwmon.glob('temp*_input'), key=lambda p: (len(p.name), p.name))
        for file in files:
            try:
                temp = int(file.read_text().strip()) / 1000
                if 0 <= temp <= 130:
                    candidates.append((preferred.index(name), round(temp)))
                    break
            except (OSError, ValueError):
                pass
    if not candidates:
        return -1
    candidates.sort(key=lambda item: item[0])
    return candidates[0][1]


def _read_proc_stat(proc=Path('/proc')):
    lines = (proc / 'stat').read_text().splitlines()
    total_line = lines[0].split()[1:9]
    times = [int(value) for value in total_line]
    if len(times) != 8 or any(value < 0 for value in times):
        raise ValueError('Invalid CPU counters')
    total = sum(times)
    idle = times[3] + times[4]
    cores = []
    for line in lines[1:]:
        parts = line.split()
        if not parts or not re.fullmatch(r'cpu\d+', parts[0]):
            break
        fields = [int(v) for v in parts[1:9]]
        if len(fields) == 8:
            cores.append((sum(fields), fields[3] + fields[4]))
    return total, idle, cores


def _read_mem_details(proc=Path('/proc')):
    mem = {}
    for line in (proc / 'meminfo').read_text().splitlines():
        key, _, value = line.partition(':')
        if key in ('MemTotal', 'MemAvailable', 'MemFree', 'Buffers', 'Cached', 'SReclaimable', 'Active(anon)', 'Inactive(anon)', 'AnonPages', 'SwapTotal', 'SwapFree'):
            try:
                mem[key] = int(value.split()[0])
            except (ValueError, IndexError):
                pass
    total = mem['MemTotal']
    available = mem['MemAvailable']
    if total <= 0 or available < 0 or available > total:
        raise ValueError('Invalid memory counters')
    used = total - available
    cached = mem.get('Cached', 0) + mem.get('SReclaimable', 0) + mem.get('Buffers', 0)
    if 'Active(anon)' in mem and 'Inactive(anon)' in mem:
        apps = mem['Active(anon)'] + mem['Inactive(anon)']
    elif 'AnonPages' in mem:
        apps = mem['AnonPages']
    else:
        apps = max(0, used - cached)
    apps = max(0, min(used, apps))
    cached = max(0, min(used, cached))
    swap_total = max(0, mem.get('SwapTotal', 0))
    swap_free = max(0, min(swap_total, mem.get('SwapFree', swap_total)))
    return {
        'memTotalKb': total,
        'memUsedKb': used,
        'memAvailableKb': available,
        'memAppsKb': apps,
        'memCachedKb': cached,
        'swapTotalKb': swap_total,
        'swapUsedKb': swap_total - swap_free,
        'ram': round(100 * (used / total)),
    }


def read_pid_identity(pid, proc=Path('/proc')):
    """Return (start_time_ticks, comm) for pid from a single nonblocking /proc/<pid>/stat read."""
    try:
        fd = os.open(f'{proc}/{pid}/stat', os.O_RDONLY | os.O_NONBLOCK | os.O_NOFOLLOW | os.O_CLOEXEC)
    except OSError:
        return None
    try:
        with os.fdopen(fd, 'r', encoding='utf-8', errors='replace') as stream:
            uid = os.fstat(stream.fileno()).st_uid
            stat_text = stream.read(4096)
    except OSError:
        return None
    end = stat_text.rfind(')')
    start = stat_text.find('(')
    if end < 0 or start < 0 or end <= start:
        return None
    tail = stat_text[end + 2:].split()
    if len(tail) < 20 or not tail[19].isdigit():
        return None
    comm = re.sub(r'[\x00-\x1f]+', ' ', stat_text[start + 1:end]).strip()[:40] or str(pid)
    return uid, tail[19], comm


def _read_processes(total_delta, prev_pids, proc=Path('/proc')):
    try:
        page_kb = max(1, os.sysconf('SC_PAGE_SIZE') // 1024)
    except (ValueError, OSError):
        page_kb = 4
    next_pids = {}
    grouped = {}
    try:
        entries = os.scandir(proc)
    except OSError:
        return [], next_pids
    with entries:
        for entry in entries:
            name_str = entry.name
            if not name_str.isdigit():
                continue
            pid = int(name_str)
            pbase = entry.path
            try:
                with open(f'{pbase}/stat', 'r', encoding='utf-8', errors='replace') as sf:
                    stat_text = sf.read()
                end = stat_text.rfind(')')
                if end < 0:
                    continue
                tail = stat_text[end + 2:].split()
                if len(tail) < 13:
                    continue
                ticks = int(tail[11]) + int(tail[12])
                start_time = tail[19] if len(tail) >= 20 and tail[19].isdigit() else ''
                with open(f'{pbase}/statm', 'r', encoding='utf-8', errors='replace') as mf:
                    statm_parts = mf.read().split()
                if len(statm_parts) < 2:
                    continue
                rss_kb = max(0, int(statm_parts[1]) * page_kb)
                start = stat_text.find('(')
                comm = stat_text[start + 1:end].strip() if 0 <= start < end else ''
                if not comm:
                    with open(f'{pbase}/comm', 'r', encoding='utf-8', errors='replace') as cf:
                        comm = cf.read().strip()
            except (OSError, ValueError, IndexError):
                continue
            name = re.sub(r'[\x00-\x1f]+', ' ', comm).strip()[:40] or name_str
            next_pids[pid] = ticks
            cpu_pct = 0.0
            if total_delta > 0 and pid in prev_pids and ticks >= prev_pids[pid]:
                cpu_pct = min(100.0, 100.0 * (ticks - prev_pids[pid]) / total_delta)
            child = {'pid': pid, 'name': name, 'startTime': start_time, 'cpu': round(cpu_pct, 1), 'rssKb': rss_kb}
            bucket = grouped.get(name)
            if bucket is None:
                grouped[name] = {'name': name, 'pid': pid, 'count': 1, 'cpu': cpu_pct, 'rssKb': rss_kb, '_leadRss': rss_kb, 'children': [child]}
            else:
                bucket['count'] += 1
                bucket['cpu'] = min(100.0, bucket['cpu'] + cpu_pct)
                bucket['rssKb'] += rss_kb
                bucket['children'].append(child)
                if rss_kb > bucket['_leadRss']:
                    bucket['pid'] = pid
                    bucket['_leadRss'] = rss_kb
    return list(grouped.values()), next_pids


def _read_net_dev(prev_bytes, elapsed, proc=Path('/proc')):
    rx_total = tx_total = 0
    try:
        lines = (proc / 'net/dev').read_text().splitlines()
    except OSError:
        return -1, -1, None
    for line in lines[2:]:
        iface, sep, rest = line.partition(':')
        if not sep:
            continue
        name = iface.strip()
        if not name or name == 'lo':
            continue
        fields = rest.split()
        if len(fields) < 9:
            continue
        try:
            rx_total += int(fields[0])
            tx_total += int(fields[8])
        except ValueError:
            pass
    current = (rx_total, tx_total)
    if prev_bytes is None or elapsed <= 0.05:
        return -1, -1, current
    prev_rx, prev_tx = prev_bytes
    if rx_total < prev_rx or tx_total < prev_tx:
        return -1, -1, current
    return round((rx_total - prev_rx) / elapsed), round((tx_total - prev_tx) / elapsed), current


def _read_disk(mount=Path('/')):
    try:
        stat = os.statvfs(mount)
    except OSError:
        return -1.0, -1.0
    total = stat.f_blocks * stat.f_frsize
    avail = stat.f_bavail * stat.f_frsize
    if total <= 0:
        return -1.0, -1.0
    used = max(0, total - avail)
    gib = 1024 ** 3
    return round(used / gib, 1), round(total / gib, 1)


def cpu_details(prev_state=None, proc=Path('/proc'), sysfs=Path('/sys'), mount=Path('/')):
    """Read per-core CPU%, frequency, temp, loadavg, memory/disk/net and top grouped processes."""
    prev = prev_state or {}
    now = time.monotonic()
    elapsed = now - prev.get('at', 0.0) if prev.get('at') else 0.0
    total, idle, raw_cores = _read_proc_stat(proc)
    prev_total = prev.get('total', 0)
    prev_idle = prev.get('idle', 0)
    prev_cores = prev.get('cores', [])
    total_delta = total - prev_total if prev_total > 0 and total > prev_total else 0
    overall_cpu = -1
    if total_delta > 0 and idle >= prev_idle:
        overall_cpu = max(0, min(100, round(100 * (1 - (idle - prev_idle) / total_delta))))
    cores_pct = []
    for index, (c_total, c_idle) in enumerate(raw_cores):
        if index < len(prev_cores):
            pt, pi = prev_cores[index]
            d = c_total - pt
            if d > 0 and c_idle >= pi:
                cores_pct.append(max(0, min(100, round(100 * (1 - (c_idle - pi) / d)))))
                continue
        cores_pct.append(0)
    mem = _read_mem_details(proc)
    load = []
    try:
        load = [token for token in (proc / 'loadavg').read_text().split()[:3]]
    except OSError:
        pass
    freq_avg, freq_max = _cpu_freq_mhz(sysfs)
    temp = _cpu_temp(sysfs)
    net_rx, net_tx, net_bytes = _read_net_dev(prev.get('net'), elapsed, proc)
    disk_used, disk_total = _read_disk(mount)
    groups, next_pids = _read_processes(total_delta, prev.get('pids', {}), proc)
    mem_total = max(1, mem['memTotalKb'])
    for item in groups:
        item.pop('_leadRss', None)
        item['cpu'] = round(item['cpu'], 1)
        item['memPct'] = round(100.0 * item['rssKb'] / mem_total, 1)
        item['children'] = sorted(item['children'], key=lambda c: (-c['cpu'], -c['rssKb'], c['pid']))[:5]
    top_cpu = sorted(groups, key=lambda item: (-item['cpu'], -item['rssKb'], item['name']))[:8]
    top_ram = sorted(groups, key=lambda item: (-item['rssKb'], -item['cpu'], item['name']))[:8]
    next_state = {'total': total, 'idle': idle, 'cores': raw_cores, 'pids': next_pids, 'net': net_bytes, 'at': now}
    return {
        'cpu': overall_cpu,
        'cores': cores_pct,
        'coreCount': len(raw_cores),
        'freqAvgMhz': freq_avg,
        'freqMaxMhz': freq_max,
        'cpuTemp': temp,
        'load': load,
        'netRxBps': net_rx,
        'netTxBps': net_tx,
        'diskUsedGb': disk_used,
        'diskTotalGb': disk_total,
        **mem,
        'topCpu': top_cpu,
        'topRam': top_ram,
    }, next_state



def main():
    mode = sys.argv[1] if len(sys.argv) > 1 else 'hardware'
    try:
        if mode in ('hardware', 'snapshot'):
            result = hardware(mode == 'snapshot')
        elif mode == 'gpu':
            result = parse_gpu(query(['nvidia-smi', '--query-gpu=utilization.gpu,temperature.gpu', '--format=csv,noheader,nounits', '-i', '0']))
        else:
            raise ValueError('Unknown mode')
        print(json.dumps(result))
    except (OSError, ValueError, KeyError, IndexError):
        print('{}')


if __name__ == '__main__':
    main()
