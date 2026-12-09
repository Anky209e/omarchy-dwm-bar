'use strict';
const fs = require('node:fs');
const path = require('node:path');
const assert = require('node:assert/strict');
const repo = path.resolve(__dirname, '..');
const source = fs.readFileSync(path.join(repo, 'DwmBar.qml'), 'utf8');
assert(source.includes('import "file:/usr/share/omarchy/shell/plugins/bar" as OmarchyBar'));
for (const match of source.matchAll(/^import "(widgets\/[^\"]+)"/gm)) {
  assert(fs.statSync(path.join(repo, match[1])).isDirectory());
}
function method(name) {
  const match = source.match(new RegExp('function ' + name + '\\(\\) \\{([\\s\\S]*?)\\n  \\}'));
  assert(match, 'Missing ' + name);
  return new Function('with(this){' + match[1] + '}');
}
const apply = method('applyBarConfig');
const normalizePosition = value => {
  const next = String(value || '').trim();
  return /^(top|bottom|left|right)$/.test(next) ? next : 'top';
};
for (const previous of [
  {position: 'bottom', background: 'opaque', layout: {left: [{id: 'unrelated.plugin'}]}},
  {position: 'left', background: 'glassy', layout: {}},
  {position: 'right', background: 'none'},
  {position: 'invalid'},
  {}
]) {
  const before = JSON.stringify(previous);
  const context = {
    position: 'top', barConfig: previous, glassy: false, glassSyncedLook: '',
    barConfigSerial: 0, layoutConfig: null, configuredExtras: [],
    normalizePosition,
    normalizeLayout: value => value,
    setRequestedTransparency(value) { this.requestedTransparent = value; },
    Util: {execDetached() {}}
  };
  apply.call(context);
  assert.equal(context.position, normalizePosition(previous.position));
  assert.deepEqual(context.layoutConfig.left.map(entry => entry.id), ['dwm.workspaces', 'dwm.music']);
  const ids = context.layoutConfig.right.map(entry => entry.id);
  for (const required of ['dwm.status', 'dwm.temperature', 'dwm.indicators', 'dwm.tray', 'omarchy.audio', 'omarchy.clock']) assert(ids.includes(required));
  assert(!JSON.stringify(context.layoutConfig).includes('anky.'));
  assert(!JSON.stringify(context.layoutConfig).includes('whitewebdev.'));
  assert.equal(context.requestedTransparent, previous.background === 'none');
  assert.equal(context.glassy, previous.background === 'glassy');
  assert.equal(JSON.stringify(previous), before, 'Enabling must not replace the previous layout');
}
const bind = method('bindRegistry');
const native = {widgets: {'omarchy.audio': {}}};
const bundled = {};
const context = {barWidgetRegistry: native, inheritedRegistry: null, bundledRegistry: bundled};
bind.call(context);
assert.equal(context.barWidgetRegistry, bundled);
assert.equal(context.inheritedRegistry, native);
bind.call(context);
assert.equal(context.inheritedRegistry, native, 'Repeated injection must not wrap the registry in itself');
const refreshed = {widgets: {'omarchy.clock': {}}};
context.barWidgetRegistry = refreshed;
bind.call(context);
assert.equal(context.inheritedRegistry, refreshed);
assert.equal(context.barWidgetRegistry, bundled);
console.log('Single-plugin checks passed: self-contained layout, preserved prior config, backgrounds, native imports and registry reinjection.');

// There remains one shared service, and no status widget owns a reader.
assert.equal((source.match(/Services\.Telemetry\s*\{/g) || []).length, 1);
assert(source.includes('Ui.Settings { telemetry: sharedTelemetry;'));
assert(source.includes('Ui.NativeSlot { telemetry: sharedTelemetry'));
for (const file of ['status/Status.qml','temperature/Temperature.qml','indicators/Indicators.qml']) {
  const widget = fs.readFileSync(path.join(repo, 'widgets', file), 'utf8');
  assert(!/\b(?:Process|Timer)\s*\{/.test(widget), file + ' must not own pollers');
}
const service = fs.readFileSync(path.join(repo,'services/Telemetry.qml'),'utf8');
assert(service.includes('worker.py'));
assert(!service.includes('id: fast'));
assert(!service.includes('id: gpuRead'));
assert(service.includes('data.event===\"spectrum\"'));
assert(service.includes('!settingsReady || hardwarePaused'));
assert(service.includes('hardwarePaused: settings.pauseSensors === true'));
assert(!service.includes('gameProbe'));
assert(!service.includes('Quickshell.Hyprland'));
const slot=fs.readFileSync(path.join(repo,'ui/NativeSlot.qml'),'utf8');
assert(slot.includes('mode===\"full\"'));
assert(source.includes('modeFor(screen.name)===\"hidden\"'));
console.log('Shared-worker checks passed: one persistent backend, no per-monitor readers, settings and monitor-aware native panels.');

const musicPanel=fs.readFileSync(path.join(repo,'widgets/music/Music.qml'),'utf8');
for(const symbol of ['⏮','⏭','▶','Ⅱ','♫'])assert(!musicPanel.includes(symbol),'UI should use Nerd Font icons: '+symbol);
assert(musicPanel.includes('component TransportButton: StateButton'));
const settingsPanel=fs.readFileSync(path.join(repo,'ui/Settings.qml'),'utf8');
assert(!settingsPanel.includes('gameClasses'));
assert(settingsPanel.includes('key:"pauseSensors"'));
console.log('Pause-sensors and consistent icon regressions passed.');

const layouts=require('../services/LayoutModel.js');
const registered={'omarchy.agents':{component:{}},'crmne.hyprmoncfg':{component:{}},'omarchy.clock':{component:{}},'dwm.settings':{component:{}},'whitewebdev.flat-tray':{component:{}},'anky.dwm-status':{component:{}}};
const configured={centerEnd:[{id:'omarchy.agents',custom:'keep'}],right:[{id:'crmne.hyprmoncfg',profile:'desk'},{id:'omarchy.agents'},{id:'omarchy.clock'},{id:'missing.plugin'},{id:'dwm.settings'},{id:'whitewebdev.flat-tray'},{id:'anky.dwm-status'}]};
const beforeConfigured=JSON.stringify(configured);
const extras=layouts.configuredExtras(configured,registered);
assert.deepEqual(extras,[{id:'omarchy.agents',custom:'keep'},{id:'crmne.hyprmoncfg',profile:'desk'}]);
assert.equal(JSON.stringify(configured),beforeConfigured);
assert.deepEqual(layouts.configuredExtras({left:['omarchy.agents'],tray:['omarchy.agents']},registered),[{id:'omarchy.agents'}]);
assert.deepEqual(layouts.configuredExtras(configured,{}),[]);
assert.deepEqual(layouts.configuredExtras(null,registered),[]);
console.log('Add-on layout regression passed: Agents and monitor widgets survive, settings stay intact, and duplicates/core/missing widgets are skipped.');

const compactMatch=service.match(/function compactFor\(name\) \{([\s\S]*?)\n  \}/);
assert(compactMatch);
const compact=new Function('name','with(this){'+compactMatch[1]+'}');
const compactContext={settings:{overflowAlways:false},extraCount:2,Quickshell:{screens:[{name:'narrow',width:1280},{name:'wide',width:2560}]},Commons:{Style:{space:n=>n}},SystemTray:{items:{values:[]}}};
assert(compact.call(compactContext,'narrow'));
assert(!compact.call(compactContext,'wide'));
compactContext.settings.overflowAlways=true;
assert(compact.call(compactContext,'wide'));
compactContext.settings.overflowAlways=false;
compactContext.Quickshell.screens[0].width=1400;
assert(!compact.call(compactContext,'narrow'));
compactContext.SystemTray.items.values=Array(8).fill({});
assert(compact.call(compactContext,'narrow'),'Tray growth should trigger compact mode');
console.log('Adaptive drawer checks passed: per-output width, forced drawer and tray growth.');

const monitorMatch=service.match(/function monitorProgram\(gpuMonitor\) \{([\s\S]*?)\n  \}/);
assert(monitorMatch);
const monitorProgram=new Function('gpuMonitor','with(this){'+monitorMatch[1]+'}');
assert.equal(monitorProgram.call({capabilities:{nvtop:true,btop:true}},true),'nvtop');
assert.equal(monitorProgram.call({capabilities:{btop:true}},true),'btop');
assert.equal(monitorProgram.call({capabilities:{htop:true}},false),'htop');
assert.equal(monitorProgram.call({capabilities:{top:true}},true),'top');
assert.equal(monitorProgram.call({capabilities:{}},false),'');
assert(!musicPanel.includes('anchors.bottom:parent.bottom; anchors.bottomMargin:Style.space(2)'));
assert(musicPanel.includes('owner:musicPanelOwner'));
console.log('Monitor fallback and music-underline regressions passed.');

const workspaceModel=require('../services/WorkspaceModel.js');
assert(workspaceModel.hasGlobalPlan('  o.workspaces.enabled = false\n'));
assert(!workspaceModel.hasGlobalPlan('-- o.workspaces.enabled = false'));
assert(!workspaceModel.hasGlobalPlan('o.workspaces.enabled = true'));
const globalValues=[{id:1,monitor:{name:'HDMI-A-1'}},{id:5,monitor:{name:'HDMI-A-1'}},{id:11,monitor:{name:'HDMI-A-1'}},{id:11,monitor:{name:'HDMI-A-1'}},{id:-1}];
const globalIds=workspaceModel.workspaceIds(1,10,globalValues,'HDMI-A-1',true);
assert.deepEqual(globalIds,[1,2,3,4,5,6,7,8,9,10,11]);
assert.equal(new Set(globalIds.map(id=>workspaceModel.label(id,10,true))).size,globalIds.length);
assert.equal(workspaceModel.label(11,10,true),'11');
assert.equal(workspaceModel.label(11,10,false),'1');
assert.deepEqual(workspaceModel.workspaceIds(1,10,globalValues,'HDMI-A-1',false),[11,12,13,14,15,16,17,18,19,20,1,5]);
assert(!slot.includes('content.item && content.item.visible ?'),'Effective visibility must not gate intrinsic width at startup');
console.log('Workspace plan and native sizing regressions passed.');

const nativeOpen=slot.match(/function open\(\)\{([\s\S]*?)\n  \}/);
assert(nativeOpen);
const openNative=new Function('with(this){'+nativeOpen[1]+'}');
let layoutCycles=0,inputCycles=0;
const keyboardContext={moduleName:'omarchy.keyboard-layout',keyboardAvailable:true,content:{item:{multipleInputs:false,multipleLayouts:true,cycleLayout(){layoutCycles++}}},InputMethodState:{cycle(){inputCycles++}}};
openNative.call(keyboardContext);
assert.equal(layoutCycles,1);assert.equal(inputCycles,0);
keyboardContext.content.item.multipleInputs=true;
openNative.call(keyboardContext);
assert.equal(layoutCycles,1);assert.equal(inputCycles,1);
keyboardContext.keyboardAvailable=false;openNative.call(keyboardContext);
assert.equal(layoutCycles,1);assert.equal(inputCycles,1);
const overflowSource=fs.readFileSync(path.join(repo,'ui/Overflow.qml'),'utf8');
assert(overflowSource.includes('&& hasControls'));
assert(overflowSource.includes('root.keyboard.available'));
assert(overflowSource.includes('root.launch("omarchy.keyboard-layout",root.monitorName)'));
assert(overflowSource.includes('drawerAnchor:button'));
console.log('Compact keyboard routing passed: native layouts, input methods and unavailable control.');

const statusSource=fs.readFileSync(path.join(repo,'widgets/status/Status.qml'),'utf8');
const tempSource=fs.readFileSync(path.join(repo,'widgets/temperature/Temperature.qml'),'utf8');
assert(statusSource.includes('Util.wheelSteps(root.volWheelAccumulator'));
assert(statusSource.includes('status==="paused"?(value>=0?""'));
assert(tempSource.includes('sensorStatus === "paused" ? (temperature >= 0 ? "ok" : rawSensorStatus)'));
assert(musicPanel.includes('progressDragging') && musicPanel.includes('onTriggered:root.syncPosition()'));
assert(settingsPanel.includes('monitorDefault'));
console.log('UI interaction and game-mode retained-value regressions passed.');

const workspacesSource=fs.readFileSync(path.join(repo,'widgets/workspaces/Workspaces.qml'),'utf8');
assert(workspacesSource.includes('/omarchy/monitors/workspaces'));
assert(workspacesSource.includes('/omarchy/monitor-workspaces'));
assert(workspacesSource.includes('Hyprland.dispatch(expression)'));
assert(workspacesSource.includes('if (root.globalPlan || root.blockOf(id) !== root.block)'));
assert(slot.includes('underFullscreen'));
assert(slot.includes('contentHidden'));
const dividerSource=fs.readFileSync(path.join(repo,'widgets/divider/Divider.qml'),'utf8');
assert(dividerSource.includes('clockVisible && cornerVisible'));
assert(dividerSource.includes('clockAvailable'));
assert(source.includes('nativeFallbackPaths') && source.includes('ensureFallbackComponents'));
assert(source.includes('scheduleFallbackSync') && source.includes('retireFallbackTimer'));
assert(!source.includes('retired[i].destroy()'),'Retired fallback components must not be destroyed synchronously mid-swap');
const fallbackFnMatch=source.match(/function ensureFallbackComponents\(\) \{([\s\S]*?)\n  \}/);
assert(fallbackFnMatch);
const runEnsureFallbacks=new Function('with(this){'+fallbackFnMatch[1]+'}');
const nativeFnMatch=source.match(/function nativeComponent\(name\) \{([\s\S]*?)\n  \}/);
assert(nativeFnMatch);
const runNativeComponent=new Function('name','with(this){'+nativeFnMatch[1]+'}');
let destroyedFallbacks=0,timerRestarts=0,createdFallbacks=0;
const fbClock={id:'fb-clock',destroy(){destroyedFallbacks++}};
const hostedClock={id:'hosted-clock'};
const fbCtx={
  root:{omarchyPath:'/usr/share/omarchy'},
  nativeFallbackPaths:{'omarchy.clock':'/shell/plugins/panels/clock/BarWidget.qml'},
  fallbackComponents:{},
  retiredFallbackComponents:[],
  inheritedRegistry:{revision:0,widgets:{}},
  retireFallbackTimer:{restart(){timerRestarts++}},
  Component:{Ready:1,Error:3},
  Qt:{createComponent(){createdFallbacks++;return{status:1,...fbClock}}},
  console:{warn(){}}
};
runEnsureFallbacks.call(fbCtx);
assert.equal(createdFallbacks,1);
assert.equal(runNativeComponent.call(fbCtx,'omarchy.clock').id,'fb-clock');
fbCtx.inheritedRegistry={revision:1,widgets:{'omarchy.clock':{component:hostedClock}}};
runEnsureFallbacks.call(fbCtx);
assert.equal(runNativeComponent.call(fbCtx,'omarchy.clock').id,'hosted-clock');
assert.equal(destroyedFallbacks,0,'Swapped fallback component must wait for deferred timer destruction');
assert.equal(timerRestarts,1);
assert.equal(fbCtx.retiredFallbackComponents.length,1);
assert(source.includes('position = normalizePosition(config.position)'));
assert(statusSource.includes('columns: root.vertical ? 1 : 7'));
assert(tempSource.includes('fixedWidth: root.vertical ? root.barSize'));
assert(musicPanel.includes('implicitWidth:root.vertical?barSize:'));
assert(overflowSource.includes('implicitWidth:root.vertical?barSize:Style.bar.statusSlot'));
assert(settingsPanel.includes('implicitWidth: root.vertical ? barSize : button.implicitWidth'));
assert(dividerSource.includes('implicitWidth: root.vertical ? barSize : Style.space(5)'));
assert(workspacesSource.includes('fixedWidth: root.vertical ? root.barSize : -1'));
assert(slot.includes('root.vertical ? barSize :'));
const traySource=fs.readFileSync(path.join(repo,'widgets/tray/Tray.qml'),'utf8');
assert(traySource.includes('chevronWidth + root.revealExtent'));
assert(traySource.includes('chevronHeight + root.revealExtent'));
assert(!traySource.includes('expandIcon.implicitWidth + root.drawerExtent'));
assert(!traySource.includes('expandIcon.implicitHeight + root.drawerExtent'));
for (const dir of [repo, path.join(repo, 'services'), path.join(repo, 'ui'), path.join(repo, 'widgets')]) {
  const stack = [dir];
  while (stack.length) {
    const cur = stack.pop();
    for (const ent of fs.readdirSync(cur, {withFileTypes: true})) {
      if (ent.name === '.git') continue;
      const full = path.join(cur, ent.name);
      if (ent.isDirectory() && cur !== repo) stack.push(full);
      else if (ent.isFile() && ent.name.endsWith('.qml')) {
        const text = fs.readFileSync(full, 'utf8');
        assert(!/(?<!Commons\.)\bColor\./.test(text), 'Unqualified Color reference in ' + full);
      }
    }
  }
}
assert(source.includes('extrasSignature'));
assert(source.includes('Component { id: clock; Ui.NativeSlot { bar: root;'));
assert(source.includes('function stats():void'));
const statsPanelSource = fs.readFileSync(path.join(repo, 'ui/StatsPanel.qml'), 'utf8');
assert(statsPanelSource.includes('KeyboardPanel') && statsPanelSource.includes('panel.whereCpu') && statsPanelSource.includes('panel.whereGpu'));
assert(statsPanelSource.includes('toggleFreeze') && statsPanelSource.includes('terminatePid') && statsPanelSource.includes('armedKillTarget') && statsPanelSource.includes('netRxBps') && statsPanelSource.includes('diskUsedGb') && statsPanelSource.includes('Qt.Key_F'));
assert(settingsPanel.includes('setBarPosition') && settingsPanel.includes('setBarBackground') && settingsPanel.includes('barPlacement') && settingsPanel.includes('barLook') && settingsPanel.includes('metadataFor') && settingsPanel.includes('compactFor') && settingsPanel.includes('saveNotice') && settingsPanel.includes('key:"visualizer"'));
assert(settingsPanel.includes('root.barRoot || root.bar') && !settingsPanel.includes('gameModeBanner'));
assert(source.includes('barRoot: root') && source.includes('function setBarBackground(look)') && source.includes('function pauseSensors():void'));
assert(!service.includes('syncGameModeDesktop') && !service.includes('data.event==="gameMode"'));
assert(service.includes('statsFrozen') && service.includes('detailsWanted') && service.includes('interval:3000') && service.includes('interval:20000'));
const workerSource=fs.readFileSync(path.join(repo,'services/worker.py'),'utf8');
assert(workerSource.includes('sampler_executor') && workerSource.includes('framerate=15'));
assert(statsPanelSource.includes('onFrozenChanged: if (telemetry) telemetry.statsFrozen = frozen'));
assert(overflowSource.includes('controlLabel') && overflowSource.includes('metadataFor') && overflowSource.includes('columns:root.vertical?1:3'));
assert(statusSource.includes('function toggleSection(section)') && statusSource.includes('Ui.StatsPanel'));
assert(tempSource.includes('function toggleStatsPanel()') && tempSource.includes('Ui.StatsPanel'));
console.log('Omarchy 4.6 workspace state, global hyprmoncfg focus, and fullscreen injection checks passed.');
