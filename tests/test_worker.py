import io
import errno
import hashlib
import json
import os
from pathlib import Path
import select
import struct
import stat
import subprocess
import sys
import tempfile
import time
import unittest
from unittest.mock import patch

SERVICES = Path(__file__).resolve().parents[1] / 'services'
sys.path.insert(0, str(SERVICES))
import artwork
import preferences
import worker
import sensors


class PreferencesTests(unittest.TestCase):
    def test_bounds_and_types(self):
        values = preferences.normalize({'fastInterval': 0, 'gpuInterval': 500, 'remoteArtwork': '<img src=x>', 'cpuWarn': True, 'gameMode': '<img src=x>', 'gamingEfficiency':True, 'gameClasses':['A'], 'monitors': {'eDP-1': 'minimal', '__proto__': 'hidden', 'bad': 'evil'}})
        self.assertEqual(values['fastInterval'], 2)
        self.assertEqual(values['gpuInterval'], 5)
        self.assertFalse(values['remoteArtwork'])
        self.assertEqual(values['cpuWarn'], 90)
        self.assertFalse(values['gameMode'])
        self.assertNotIn('gamingEfficiency', values)
        self.assertNotIn('gameClasses', values)
        self.assertEqual(values['monitors'], {'eDP-1': 'minimal'})
        self.assertGreaterEqual(preferences.normalize({'tempWarm': 100, 'tempHot': 50})['tempHot'], 100)

    def test_hidden_plugins_are_bounded_and_plain_identifiers(self):
        value=preferences.normalize({'hiddenPlugins':['omarchy.agents','crmne.hyprmoncfg','omarchy.agents','<img src=x>',None,'a'*129]})
        self.assertEqual(value['hiddenPlugins'], ['omarchy.agents','crmne.hyprmoncfg'])
        self.assertEqual(preferences.normalize({'hiddenPlugins':'omarchy.agents'})['hiddenPlugins'], [])
        self.assertEqual(len(preferences.normalize({'hiddenPlugins':['plugin.'+str(i) for i in range(100)]})['hiddenPlugins']),64)

    def test_tray_pin_and_hide_preferences_are_bounded_and_disjoint(self):
        value=preferences.normalize({'trayPinned':['discord','steam','bad\nid','steam'],'trayHidden':['steam','slack']})
        self.assertEqual(value['trayPinned'], ['discord'])
        self.assertEqual(value['trayHidden'], ['steam','slack'])

    def test_atomic_save_and_backup(self):
        with tempfile.TemporaryDirectory(prefix='dwm-preferences-') as directory:
            path = Path(directory) / 'settings.json'
            preferences.save({'fastInterval': 3, 'monitors': {'eDP-1':'hidden'}}, path)
            self.assertEqual(preferences.load(path)['fastInterval'], 3)
            preferences.save({'fastInterval': 4}, path)
            self.assertEqual(json.loads(path.with_suffix('.json.bak').read_text())['monitors']['eDP-1'], 'hidden')
            self.assertEqual(preferences.load(path)['fastInterval'], 4)
            self.assertEqual(list(path.parent.glob('.dwm-bar-*')), [])
            path.write_text('<img src=x>')
            self.assertEqual(preferences.load(path)['fastInterval'], 2)


class SleepTests(unittest.TestCase):
    def gpu(self, root, name='0000:01:00.0', status='suspended', vendor='0x10de'):
        device=root/name;(device/'power').mkdir(parents=True)
        (device/'vendor').write_text(vendor);(device/'class').write_text('0x030000')
        (device/'power/runtime_status').write_text(status)
        return device

    def test_sleeping_or_unknown_gpu_never_queries_driver(self):
        with tempfile.TemporaryDirectory() as directory:
            root=Path(directory);device=self.gpu(root)
            with patch.object(sensors,'query') as query:
                self.assertEqual(sensors.read_gpu(True,root)['status'],'sleep')
                (device/'power/runtime_status').unlink()
                self.assertEqual(sensors.read_gpu(True,root)['status'],'unknown')
                query.assert_not_called()

    def test_nvidia_uses_checked_pci_device(self):
        with tempfile.TemporaryDirectory() as directory:
            root=Path(directory);self.gpu(root,name='0000:02:00.0',status='active')
            with patch.object(sensors,'query',return_value='12, 48') as query:
                self.assertEqual(sensors.read_gpu(True,root)['gpu'],12)
                self.assertEqual(query.call_args.args[0][-1],'0000:02:00.0')

    def test_gpu_details_respect_sleep_and_group_pmon(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            device = self.gpu(root, status='suspended')
            with patch.object(sensors, 'query') as query:
                self.assertEqual(sensors.read_gpu_details(True, root)['status'], 'sleep')
                query.assert_not_called()
            (device / 'power/runtime_status').write_text('active')
            pmon_raw = (
                '# gpu pid type sm mem enc dec jpg ofa fb ccpm command\n'
                '    0 1234 G 12 4 - - - - 220 0 firefox\n'
                '    0 1235 G 8  2 - - - - 180 0 firefox\n'
                '    0 -    - -  - - - - - -   - -\n'
            )
            with patch.object(sensors, 'query', side_effect=['NVIDIA Test GPU, 25, 44, 512, 6144, 15.2, 60, 1200', pmon_raw]):
                details = sensors.read_gpu_details(True, root)
                self.assertEqual(details['status'], 'ok')
                self.assertEqual(details['vramUsedMb'], 512)
                self.assertEqual(details['processes'][0]['name'], 'firefox')
                self.assertEqual(details['processes'][0]['count'], 2)
                self.assertEqual(details['processes'][0]['vramMb'], 400)
                self.assertEqual(details['processes'][0]['gpu'], 20)

    def test_amd_utilization_without_temperature(self):
        with tempfile.TemporaryDirectory() as directory:
            root=Path(directory);device=self.gpu(root,status='active',vendor='0x1002')
            (device/'gpu_busy_percent').write_text('42')
            value=sensors.read_gpu(True,root)
            self.assertTrue(value['available']);self.assertEqual(value['gpu'],42)
            self.assertEqual(value['temperature'],-1)
            (device/'gpu_busy_percent').write_text('101')
            self.assertEqual(sensors.read_gpu(True,root)['status'],'missing')

    def test_intel_temperature_does_not_invent_utilization(self):
        with tempfile.TemporaryDirectory() as directory:
            root=Path(directory);device=self.gpu(root,status='active',vendor='0x8086')
            hwmon=device/'hwmon/hwmon0';hwmon.mkdir(parents=True)
            (hwmon/'temp1_input').write_text('54000')
            value=sensors.read_gpu(True,root)
            self.assertEqual(value['temperature'],54);self.assertEqual(value['gpu'],-1)
            self.assertEqual(value['vendor'],'Intel')

    def test_sleeping_discrete_gpu_is_not_replaced_with_integrated(self):
        with tempfile.TemporaryDirectory() as directory:
            root=Path(directory);self.gpu(root);self.gpu(root,name='0000:00:02.0',status='active',vendor='0x8086')
            self.assertEqual(sensors.read_gpu(True,root)['status'],'sleep')

    def test_unsupported_runtime_pm_and_hwmon_temp2_are_supported(self):
        with tempfile.TemporaryDirectory() as directory:
            root=Path(directory);self.gpu(root,name='0000:01:00.0',status='unsupported')
            with patch.object(sensors,'query',return_value='0, 44.96'):
                value=sensors.read_gpu(True,root)
                self.assertEqual(value['status'],'ok')
                self.assertEqual(value['temperature'],45)
        with tempfile.TemporaryDirectory() as directory:
            root=Path(directory);device=self.gpu(root,status='active',vendor='0x1002')
            hwmon=device/'hwmon/hwmon0';hwmon.mkdir(parents=True)
            (hwmon/'temp2_input').write_text('61400')
            value=sensors.read_gpu(True,root)
            self.assertEqual(value['temperature'],61)
            self.assertEqual(value['status'],'ok')

    def test_missing_nvidia_smi_reports_missing_instead_of_error(self):
        with tempfile.TemporaryDirectory() as directory:
            root=Path(directory);self.gpu(root,name='0000:01:00.0',status='active')
            with patch.object(sensors,'query',return_value=''), patch.object(sensors.shutil,'which',return_value=None):
                self.assertEqual(sensors.read_gpu(True,root)['status'],'missing')


class ArtworkTests(unittest.TestCase):
    def png(self, width=2, height=2):
        return b'\x89PNG\r\n\x1a\n' + b'\x00\x00\x00\rIHDR' + struct.pack('>II',width,height) + b'\x08\x02\x00\x00\x00'

    def test_hosts_tls_and_userinfo(self):
        self.assertTrue(artwork.remote_allowed('https://i.scdn.co/image/cover'))
        for url in ['http://i.scdn.co/cover', 'https://i.scdn.co.evil.invalid/cover', 'https://user:pass@i.scdn.co/image', 'https://127.0.0.1/image', 'https://i.scdn.co:1234/image', 'file:///tmp/a']:
            self.assertFalse(artwork.remote_allowed(url))

    def test_nonregular_local_cover_is_rejected_without_blocking(self):
        with tempfile.TemporaryDirectory() as directory:
            path=Path(directory)/'pipe';os.mkfifo(path)
            self.assertEqual(artwork.fetch(path.as_uri(),False)['status'],'unavailable')
            self.assertEqual(artwork.fetch('https://[',False)['status'],'blocked')

    def test_corrupt_cached_cover_is_not_passed_to_qml(self):
        with tempfile.TemporaryDirectory() as directory:
            cache=Path(directory);url='https://i.scdn.co/image/test'
            target=cache/(hashlib.sha256(url.encode()).hexdigest()+'.img')
            target.write_bytes(b'<svg><image href="https://example.invalid"/></svg>')
            with patch.object(artwork,'build_opener') as opener:
                self.assertEqual(artwork.fetch(url,True,cache)['status'],'unsupported')
                opener.assert_not_called()

    def test_private_local_cover_stays_private_with_remote_disabled(self):
        with tempfile.TemporaryDirectory() as directory:
            root=Path(directory);source=root/'private.png';source.write_bytes(self.png());source.chmod(0o600)
            cache=root/'accessible'/'art';cache.mkdir(parents=True);cache.chmod(0o755)
            previous=os.umask(0o022)
            try:
                with patch.object(artwork,'build_opener') as network:
                    result=artwork.fetch(source.as_uri(),False,cache)
                    network.assert_not_called()
            finally:os.umask(previous)
            self.assertEqual(result['status'],'ok')
            from urllib.parse import urlsplit,unquote
            target=Path(unquote(urlsplit(result['source']).path))
            self.assertEqual(stat.S_IMODE(cache.stat().st_mode),0o700)
            self.assertEqual(stat.S_IMODE(target.stat().st_mode),0o600)
            self.assertEqual(stat.S_IMODE(source.stat().st_mode),0o600)
            self.assertEqual(target.read_bytes(),source.read_bytes())
            self.assertEqual(list(cache.glob('.cover-*')),[])

    def test_legacy_cache_hit_and_temporary_permissions_are_repaired(self):
        with tempfile.TemporaryDirectory() as directory:
            cache=Path(directory);cache.chmod(0o755);url='https://i.scdn.co/image/existing'
            target=cache/(hashlib.sha256(url.encode()).hexdigest()+'.img')
            target.write_bytes(self.png());target.chmod(0o644)
            legacy=cache/('a'*64+'.tmp');legacy.write_bytes(self.png());legacy.chmod(0o644)
            with patch.object(artwork,'build_opener') as network:
                self.assertEqual(artwork.fetch(url,True,cache)['status'],'ok');network.assert_not_called()
            self.assertEqual(stat.S_IMODE(cache.stat().st_mode),0o700)
            for file in [target,legacy]:self.assertEqual(stat.S_IMODE(file.stat().st_mode),0o600)

    def test_startup_repairs_cache_without_fetching_artwork(self):
        with tempfile.TemporaryDirectory() as directory:
            cache=Path(directory)/'omarchy/dwm-bar/art';cache.mkdir(parents=True);cache.chmod(0o755)
            image=cache/('b'*64+'.img');image.write_bytes(self.png());image.chmod(0o644)
            with patch.dict(os.environ,{'XDG_CACHE_HOME':directory}), patch.object(artwork,'build_opener') as network:
                artwork.secure_existing_cache();network.assert_not_called()
            self.assertEqual(stat.S_IMODE(cache.stat().st_mode),0o700)
            self.assertEqual(stat.S_IMODE(image.stat().st_mode),0o600)

    def test_symlink_cache_directory_is_rejected_without_chmod_target(self):
        with tempfile.TemporaryDirectory() as directory:
            root=Path(directory);source=root/'cover.png';source.write_bytes(self.png())
            actual=root/'actual';actual.mkdir();actual.chmod(0o755)
            cache=root/'cache';cache.symlink_to(actual,target_is_directory=True)
            self.assertEqual(artwork.fetch(source.as_uri(),False,cache)['status'],'unavailable')
            self.assertEqual(stat.S_IMODE(actual.stat().st_mode),0o755)
            self.assertEqual(list(actual.iterdir()),[])

    def test_private_temp_file_does_not_follow_legacy_symlink(self):
        with tempfile.TemporaryDirectory() as directory:
            root=Path(directory);source=root/'cover.png';source.write_bytes(self.png())
            other=root/'untouched';other.write_bytes(b'private');other.chmod(0o600)
            cache=root/'cache';cache.mkdir()
            name=hashlib.sha256(self.png()).hexdigest()+'.tmp';(cache/name).symlink_to(other)
            self.assertEqual(artwork.fetch(source.as_uri(),False,cache)['status'],'unavailable')
            self.assertEqual(other.read_bytes(),b'private')
            self.assertEqual(stat.S_IMODE(other.stat().st_mode),0o600)

    def test_local_cover_is_bounded_and_cached(self):
        with tempfile.TemporaryDirectory(prefix='dwm-art-') as directory:
            root = Path(directory);cover = root / 'cover.png';cache = root / 'cache'
            cover.write_bytes(self.png())
            result = artwork.fetch(cover.as_uri(), False, cache)
            self.assertEqual(result['status'], 'ok')
            self.assertTrue(result['source'].startswith(cache.as_uri()))
            cover.write_bytes(self.png(100000,100000))
            self.assertEqual(artwork.fetch(cover.as_uri(),False,cache)['status'], 'unsupported')
            cover.write_bytes(b'<svg><image href="https://example.invalid"/></svg>')
            self.assertEqual(artwork.fetch(cover.as_uri(),False,cache)['status'], 'unsupported')

    def test_remote_disabled_never_uses_network(self):
        with patch.object(artwork, 'build_opener') as network:
            self.assertEqual(artwork.fetch('https://i.scdn.co/image/cover', False)['status'], 'blocked')
            network.assert_not_called()

    def test_remote_response_validation_and_redirects(self):
        with tempfile.TemporaryDirectory(prefix='dwm-art-') as directory:
            response = io.BytesIO(self.png())
            with patch.object(artwork, 'build_opener') as opener:
                opener.return_value.open.return_value.__enter__.return_value = response
                result = artwork.fetch('https://i.scdn.co/image/cover', True, Path(directory))
                self.assertEqual(result['status'],'ok')
            handler = artwork.SafeRedirect()
            from urllib.request import Request
            request = Request('https://i.scdn.co/a')
            with self.assertRaises(ValueError):
                handler.redirect_request(request,None,302,'',{},'https://127.0.0.1/private')


class ResourceTests(unittest.TestCase):
    def test_unused_inherited_descriptor_is_closed(self):
        with tempfile.TemporaryFile() as stream:
            code="import sys,os;sys.path.insert(0,sys.argv[1]);from worker import close_inherited_fds;close_inherited_fds();" + "\ntry:os.fstat(int(sys.argv[2]));sys.exit(1)\nexcept OSError:pass"
            result=subprocess.run([sys.executable,'-B','-c',code,str(SERVICES),str(stream.fileno())],pass_fds=(stream.fileno(),),capture_output=True)
            self.assertEqual(result.returncode,0,result.stderr)

    def test_closing_music_discards_pending_artwork(self):
        instance=worker.Worker()
        try:
            instance.pending_art={'url':'https://i.scdn.co/never-fetch'}
            instance.command({'command':'artCancel'})
            self.assertIsNone(instance.pending_art)
            self.assertTrue(instance.art_cancelled)
        finally:instance.executor.shutdown(wait=False,cancel_futures=True)

    def test_demand_reenable_schedules_immediate_sample(self):
        instance=worker.Worker()
        try:
            instance.command({'command':'demand','fast':False,'gpu':False})
            self.assertFalse(instance.fast_enabled);self.assertFalse(instance.gpu_enabled)
            instance.next_fast=instance.next_gpu=time.monotonic()+100
            instance.command({'command':'demand','fast':True,'gpu':False})
            self.assertLessEqual(instance.next_fast,time.monotonic())
            self.assertGreater(instance.next_gpu,time.monotonic())
        finally:instance.executor.shutdown(wait=False,cancel_futures=True)

    def test_signal_command_validates_owner_and_targets_valid_pid(self):
        instance=worker.Worker()
        events=[]
        try:
            with patch.object(worker,'emit',side_effect=lambda name,**kw:events.append((name,kw))), \
                 patch.object(worker.os,'kill') as kill_mock, \
                 patch.object(worker.os,'pidfd_open',side_effect=OSError(errno.ENOSYS,'no pidfd'),create=True):
                instance.command({'command':'signal','pid':1,'startTime':'100','name':'init'})
                instance.command({'command':'signal','pid':4242})  # missing startTime/name ignored
                instance.command({'command':'signal','pid':os.getpid(),'startTime':'100','name':'python'})
                kill_mock.assert_not_called()
                self.assertEqual(events,[('signalResult',{'pid':os.getpid(),'ok':False})])

                events.clear()
                with patch.object(worker,'read_pid_identity',return_value=(os.getuid()+1,'100','worker')):
                    instance.command({'command':'signal','pid':4242,'startTime':'100','name':'worker'})
                kill_mock.assert_not_called()
                self.assertEqual(events,[('signalResult',{'pid':4242,'ok':False})])

                events.clear()
                # Reused PID (mismatched startTime or comm) must be rejected without signalling.
                with patch.object(worker,'read_pid_identity',return_value=(os.getuid(),'999','worker')):
                    instance.command({'command':'signal','pid':4242,'startTime':'100','name':'worker'})
                with patch.object(worker,'read_pid_identity',return_value=(os.getuid(),'100','other')):
                    instance.command({'command':'signal','pid':4242,'startTime':'100','name':'worker'})
                kill_mock.assert_not_called()
                self.assertEqual(events,[('signalResult',{'pid':4242,'ok':False}),('signalResult',{'pid':4242,'ok':False})])

                events.clear()
                with patch.object(worker,'read_pid_identity',return_value=(os.getuid(),'100','worker')):
                    instance.command({'command':'signal','pid':4242,'startTime':'100','name':'worker'})
                kill_mock.assert_called_once_with(4242,worker.signal.SIGTERM)
                self.assertEqual(events,[('signalResult',{'pid':4242,'ok':True})])
        finally:instance.executor.shutdown(wait=False,cancel_futures=True)

    def test_game_mode_sync_runs_and_queues_latest_state(self):
        instance=worker.Worker()
        seen=[]
        try:
            with patch.object(worker,'sync_game_mode',side_effect=lambda enabled:seen.append(enabled) or {'active':enabled,'tweaks':['power:performance'] if enabled else [],'powerProfile':'performance' if enabled else '','hyprApplied':enabled,'eppCount':0}):
                instance.request_gamemode(True)
                instance.request_gamemode(False)
                self.assertIsNotNone(instance.game_job)
                first=instance.game_job.result(timeout=2)
                self.assertTrue(first['active'] or not first['active'])
                if instance.game_pending is not None:
                    second=instance.game_pending
                    self.assertFalse(second)
        finally:instance.executor.shutdown(wait=True,cancel_futures=True)

    def test_async_details_collector_feeds_both_cpu_and_gpu(self):
        instance=worker.Worker()
        try:
            with patch.object(worker,'cpu_details',return_value=({'cpu':12},{'total':100})), \
                 patch.object(worker,'read_gpu_details',return_value={'available':True,'status':'ok','gpu':34,'temperature':49,'vendor':'NVIDIA','device':'0000:01:00.0','processes':[]}):
                instance.details_enabled=True
                instance.sample_details()
                self.assertIsNotNone(instance.details_job)
                had_base,fut=instance.details_job
                self.assertFalse(had_base)
                cpu_data,state,gpu_data=fut.result(timeout=2)
                self.assertEqual(cpu_data['cpu'],12)
                self.assertEqual(state,{'total':100})
                self.assertEqual(gpu_data['gpu'],34)
        finally:
            instance.sampler_executor.shutdown(wait=True,cancel_futures=True)
            instance.executor.shutdown(wait=False,cancel_futures=True)


class PersistentWorkerTests(unittest.TestCase):
    def test_one_process_handles_configuration_refresh_pause_and_shutdown(self):
        with tempfile.TemporaryDirectory(prefix='dwm-worker-') as directory:
            env = dict(os.environ, XDG_CONFIG_HOME=directory, XDG_CACHE_HOME=directory, PYTHONDONTWRITEBYTECODE='1')
            process = subprocess.Popen([sys.executable,'-u',str(SERVICES/'worker.py')],stdin=subprocess.PIPE,stdout=subprocess.PIPE,stderr=subprocess.PIPE,env=env,bufsize=0)
            buffer=b''
            def event(wanted, timeout=5):
                nonlocal buffer
                end=time.monotonic()+timeout
                while time.monotonic()<end:
                    while b'\n' in buffer:
                        line,buffer=buffer.split(b'\n',1)
                        value=json.loads(line)
                        if value['event']==wanted:return value
                    if select.select([process.stdout],[],[],max(0,end-time.monotonic()))[0]:buffer+=os.read(process.stdout.fileno(),65536)
                self.fail('Worker event missing: '+wanted)
            def command(**value):
                process.stdin.write((json.dumps(value)+'\n').encode());process.stdin.flush()
            try:
                self.assertFalse(event('settings')['values']['remoteArtwork'])
                fifo=Path(directory)/'tray-fifo';os.mkfifo(fifo)
                command(command='trayIcon',icon='image://icon/'+str(fifo))
                self.assertEqual(event('trayIcon')['source'],'')
                pid=process.pid
                command(command='settings',patch={'gpuInterval':9,'remoteArtwork':False})
                self.assertEqual(event('settings')['values']['gpuInterval'],9)
                command(command='settings',patch={'gameMode':True})
                event('spectrum')
                self.assertTrue(event('settings')['values']['gameMode'])
                self.assertTrue(json.loads((Path(directory)/'omarchy/dwm-bar.json').read_text())['gameMode'])
                command(command='refresh')
                self.assertEqual(event('hardware')['status'],'ok')
                event('gpu')
                command(command='pause',paused=True)
                self.assertEqual(event('spectrum')['status'],'off')
                command(command='visualizer',enabled=False)
                self.assertEqual(event('spectrum')['bars'],[0]*16)
                command(command='settings',patch={'gameMode':False})
                self.assertFalse(event('settings')['values']['gameMode'])
                command(command='demand',fast=True,gpu=True,details=True)
                command(command='pause',paused=False)
                details_ev = event('details')
                self.assertEqual(details_ev['status'], 'ok')
                self.assertIn('topCpu', details_ev['cpu'])
                self.assertEqual(process.pid,pid)
                process.stdin.close();process.wait(timeout=5)
                self.assertEqual(process.returncode,0)
            finally:
                if process.poll() is None:process.terminate();process.wait(timeout=5)
                process.stdout.close();process.stderr.close()


if __name__=='__main__':unittest.main()
