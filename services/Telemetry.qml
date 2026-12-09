import QtQuick
import Quickshell
import qs.Commons as Commons
import Quickshell.Services.SystemTray
import Quickshell.Io
import Quickshell.Services.Pipewire
import Quickshell.Services.Mpris
import qs.Commons
import "TelemetryModel.js" as Model
import "WorkspaceModel.js" as WorkspaceModel
import "TrayIconPolicy.js" as TrayIconPolicy

Item {
  id: root
  ThemePalette { id:sharedPalette }
  readonly property QtObject themePalette:sharedPalette
  property bool globalWorkspacePlan:false
  property bool clockAvailable:true
  FileView {
    path:(Quickshell.env("XDG_CONFIG_HOME") || Quickshell.env("HOME")+"/.config")+"/hypr/hyprmoncfg-monitors.lua"
    watchChanges:true;printErrors:false
    onLoaded:root.globalWorkspacePlan=WorkspaceModel.hasGlobalPlan(text())
    onFileChanged:reload()
    onLoadFailed:root.globalWorkspacePlan=false
  }
  property var shell: null
  property var settings: ({fastInterval:2,gpuInterval:5,cpuWarn:90,ramWarn:90,gpuWarn:95,tempWarm:75,tempHot:85,musicWidth:240,overflowAlways:false,gameMode:false,sleepAware:true,visualizer:true,remoteArtwork:false,showCpu:true,showRam:true,showGpu:true,showVolume:true,showTemperature:true,showIndicators:true,showTray:true,showConnections:true,showMusic:true,showPlugins:true,monitorDefault:"full",monitors:{},hiddenPlugins:[],trayPinned:[],trayHidden:[]})
  property var hardware: ({total:0,idle:0,cpu:-1,ram:-1})
  property var gpu: ({available:false,gpu:-1,temperature:-1})
  property string fastState: "loading"
  property string gpuState: "loading"
  property real fastAt: 0
  property real gpuAt: 0
  property real now: Date.now()
  property double savedAt: 0
  property var capabilities: ({})
  property string gpuVendor: ""
  property string gpuDevice: ""
  property var gameModeInfo: ({active:false,tweaks:[],powerProfile:"",hyprApplied:false,eppCount:0})
  property bool gameRestoreAwake: false
  property bool gameRestoreDnd: false
  function monitorProgram(gpuMonitor) {
    if(gpuMonitor && capabilities.nvtop)return "nvtop"
    if(capabilities.btop)return "btop"
    if(capabilities.htop)return "htop"
    return capabilities.top?"top":""
  }
  function launchMonitor(gpuMonitor) {
    var program=monitorProgram(gpuMonitor)
    if(program)Quickshell.execDetached(["omarchy","launch","terminal","-e",program])
  }
  property bool settingsError: false
  property bool settingsReady: false
  property int fastRequests: 0
  property int gpuRequests: 0
  property bool recording: false
  property int restartCount: 0
  readonly property bool fullOutputVisible: {
    var screens=Quickshell.screens
    for(var i=0;i<screens.length;i++)if(modeFor(screens[i].name)==="full")return true
    return false
  }
  readonly property bool fastWanted: fullOutputVisible && (settings.showCpu || settings.showRam)
  readonly property bool gpuWanted: fullOutputVisible && (settings.showGpu || settings.showTemperature)
  onFastWantedChanged: { if(fastWanted){now=Date.now();fastAt=now} syncWorker() }
  onGpuWantedChanged: { if(gpuWanted){now=Date.now();gpuAt=now} syncWorker() }
  readonly property bool hardwarePaused: settings.gameMode === true
  readonly property string hardwareStatus: hardwarePaused ? "paused" : fastState === "ok" && now-fastAt > Math.max(10000,settings.fastInterval*3000) ? "stale" : fastState
  readonly property string gpuStatus: hardwarePaused ? "paused" : gpuState === "ok" && now-gpuAt > Math.max(15000,settings.gpuInterval*3000) ? "stale" : gpuState
  readonly property var idle: shell ? shell.firstPartyServiceFor("omarchy.idle") : null
  readonly property var night: shell ? shell.firstPartyServiceFor("omarchy.nightlight") : null
  readonly property var notifications: shell ? shell.firstPartyServiceFor("omarchy.notifications") : null
  readonly property var state: ({awake:idle ? idle.stayAwake:false,night:night ? night.enabled:false,recording:recording,dnd:notifications ? notifications.doNotDisturb:false})
  readonly property var sink: Pipewire.defaultAudioSink
  readonly property int volumePercent: sink && sink.audio ? Math.round(sink.audio.volume*100) : -1
  readonly property bool muted: sink && sink.audio ? sink.audio.muted : false
  PwObjectTracker { objects: root.sink ? [root.sink] : [] }

  readonly property var players: Mpris.players.values
  property var selectedPlayer: null
  readonly property var player: {
    if (selectedPlayer && players.indexOf(selectedPlayer)>=0) return selectedPlayer
    for (var i=0;i<players.length;i++) if(players[i].isPlaying) return players[i]
    for (var j=0;j<players.length;j++) if(players[j].trackTitle) return players[j]
    return players.length ? players[0] : null
  }
  property int liveTrayFrames:0
  property var trayPixmapSources: ({})
  property var trayPixmapPending: ({})
  function trayPixmapSource(raw,identity,attention) {
    if(!/^(?:image:\/\/(?:qsimage|qspixmap)\/)[0-9]+(?:\/[0-9]+)?$/.test(raw) || !identity || identity.length>256)return ""
    var key="item:"+identity,request=raw+(attention?":attention":":normal"),old=trayPixmapSources[key]
    if(old && old.request===request)return old.source
    if(trayPixmapPending[key]!==request && (old || trayPixmapPending[key] || Object.keys(trayPixmapSources).length+Object.keys(trayPixmapPending).length<64)) {
      trayPixmapPending[key]=request
      send({command:"trayPixmap",identity:identity,request:request,attention:attention===true})
    }
    return old?old.source:""
  }
  property var trayIconSources: ({})
  property var trayIconPending: ({})
  function trayIconSource(value,identity,attention) {
    var raw=String(value || ""),policy=TrayIconPolicy.classify(raw)
    if(raw.indexOf("image://qspixmap/")===0 || raw.indexOf("image://qsimage/")===0)return trayPixmapSource(raw,String(identity || ""),attention)
    if(!policy.local)return policy.source
    if(Object.prototype.hasOwnProperty.call(trayIconSources,raw))return trayIconSources[raw] || policy.source
    if(!trayIconPending[raw] && Object.keys(trayIconPending).length<32 && Object.keys(trayIconSources).length+Object.keys(trayIconPending).length<64) {
      trayIconPending[raw]=true
      send({command:"trayIcon",icon:raw})
    }
    return policy.source
  }
  property var keyboards: ({})
  function reportKeyboard(name,state) {
    if(!name)return
    var previous=keyboards[name]
    if(state && previous && previous.label===state.label && previous.available===state.available)return
    var next={};for(var key in keyboards)if(key!==name)next[key]=keyboards[key]
    if(state)next[name]=state
    keyboards=next
  }
  property var musicUsers: ({})
  readonly property bool musicOpen: Object.keys(musicUsers).length>0
  property var statsUsers: ({})
  readonly property bool statsOpen: Object.keys(statsUsers).length>0
  property bool statsFrozen: false
  readonly property bool detailsWanted: statsOpen && !statsFrozen
  property string statsSection: "cpu"
  property string detailsStatus: "idle"
  property var detailsCpu: ({cores:[],coreCount:0,freqAvgMhz:-1,freqMaxMhz:-1,cpuTemp:-1,load:[],netRxBps:-1,netTxBps:-1,diskUsedGb:-1,diskTotalGb:-1,memTotalKb:0,memUsedKb:0,memAvailableKb:0,memAppsKb:0,memCachedKb:0,swapTotalKb:0,swapUsedKb:0,topCpu:[],topRam:[]})
  property var detailsGpu: ({available:false,status:"loading",vendor:"",device:"",name:"",gpu:-1,temperature:-1,vramUsedMb:-1,vramTotalMb:-1,powerW:-1,powerLimitW:-1,clockMhz:-1,processes:[]})
  property var cpuHistory: ([])
  property var ramHistory: ([])
  property var gpuHistory: ([])
  function pushHistory(list, value) {
    if (typeof value !== "number" || !isFinite(value) || value < 0) return list
    var next = list.slice(-23)
    next.push(Math.max(0, Math.min(100, Math.round(value))))
    return next
  }
  readonly property bool visualizerWanted: musicOpen && !!player && player.isPlaying && settings.visualizer && !hardwarePaused
  property var spectrum: []
  property string spectrumState: "off"
  property string artSource: ""
  property string artState: "none"
  property string artRequest: ""
  readonly property string trackArt: player ? String(player.trackArtUrl || "").slice(0,4096) : ""

  function send(message) { if(worker.running) worker.write(JSON.stringify(message)+"\n") }
  function save(patch) { send({command:"settings",patch:patch}) }
  property int extraCount: 0
  function compactFor(name) {
    var screens=Quickshell.screens
    for(var i=0;i<screens.length;i++)if(screens[i].name===name)
      return settings.overflowAlways || screens[i].width < Commons.Style.space(1300 + extraCount*27 + Math.min(12,SystemTray.items.values.length)*27)
    return settings.overflowAlways===true
  }
  function pluginVisible(name) { return (settings.hiddenPlugins || []).indexOf(name)<0 }
  function togglePlugin(name) {
    var next=(settings.hiddenPlugins || []).slice(), at=next.indexOf(name)
    if(at<0)next.push(name);else next.splice(at,1)
    save({hiddenPlugins:next})
  }
  function toggleTrayPin(id) {
    var p=(settings.trayPinned || []).slice(), h=(settings.trayHidden || []).slice()
    var at=p.indexOf(id)
    if(at>=0)p.splice(at,1)
    else {
      p.push(id)
      var hi=h.indexOf(id);if(hi>=0)h.splice(hi,1)
    }
    save({trayPinned:p,trayHidden:h})
  }
  function toggleTrayHide(id) {
    var p=(settings.trayPinned || []).slice(), h=(settings.trayHidden || []).slice()
    var at=h.indexOf(id)
    if(at>=0)h.splice(at,1)
    else {
      h.push(id)
      var pi=p.indexOf(id);if(pi>=0)p.splice(pi,1)
    }
    save({trayPinned:p,trayHidden:h})
  }
  function resetAppearance() {
    save({fastInterval:2,gpuInterval:5,cpuWarn:90,ramWarn:90,gpuWarn:95,tempWarm:75,tempHot:85,musicWidth:240,showCpu:true,showRam:true,showGpu:true,showVolume:true,showTemperature:true,showIndicators:true,showTray:true,showConnections:true,showMusic:true,showPlugins:true,hiddenPlugins:[]})
  }
  function modeFor(name) { return settings.monitors[name] || settings.monitorDefault || "full" }
  function setMonitor(name,mode) {
    var next={};for(var key in settings.monitors)next[key]=settings.monitors[key]
    next[name]=mode;save({monitors:next})
  }
  function setMusicOpen(name,open) {
    var next={};for(var key in musicUsers)if(key!==name)next[key]=true
    if(open)next[name]=true
    musicUsers=next
  }
  function setStatsOpen(name,open) {
    var next={};for(var key in statsUsers)if(key!==name)next[key]=true
    if(open)next[name]=true
    statsUsers=next
  }
  function syncWorker() {
    send({command:"demand",fast:fastWanted,gpu:gpuWanted,details:detailsWanted})
    send({command:"pause",paused:!settingsReady || hardwarePaused})
    send({command:"visualizer",enabled:visualizerWanted})
  }
  property bool artPolicy:false
  function requestArt() {
    if(artRequest===trackArt && artPolicy===settings.remoteArtwork && ["loading","ok","blocked","unsupported"].indexOf(artState)>=0)return
    artPolicy=settings.remoteArtwork
    artSource="";artState=trackArt ? "loading":"none";artRequest=trackArt
    if(musicOpen && trackArt)send({command:"art",url:trackArt,request:trackArt})
  }
  function refreshHardware() { send({command:"refresh",details:detailsWanted}) }
  function terminatePid(pid, startTime, name) {
    var num = Number(pid)
    var st = String(startTime || "")
    var procName = String(name || "")
    if (Number.isInteger(num) && num > 1 && st.length > 0 && procName.length > 0)
      send({command:"signal",pid:num,startTime:st,name:procName})
  }
  function setBarPosition(barObj, edge) {
    if (barObj && typeof barObj.setBarPosition === "function") barObj.setBarPosition(edge)
    else if (edge === "top" || edge === "bottom" || edge === "left" || edge === "right") Quickshell.execDetached(["omarchy-bar", "position", edge])
  }
  function setBarBackground(barObj, look) {
    if (barObj && typeof barObj.setBarBackground === "function") barObj.setBarBackground(look)
    else if (look === "opaque" || look === "glassy" || look === "none") Quickshell.execDetached(["omarchy-bar", "background", look])
  }
  function syncGameModeDesktop(enabled) {
    if (!settingsReady) return
    if (enabled) {
      gameRestoreAwake = !!(idle && idle.stayAwake)
      gameRestoreDnd = !!(notifications && notifications.doNotDisturb)
      if (idle && !idle.stayAwake) idle.setIdleEnabled(false)
      if (notifications && !notifications.doNotDisturb) notifications.setDoNotDisturb(true)
    } else {
      if (!gameRestoreAwake && idle && idle.stayAwake) idle.setIdleEnabled(true)
      if (!gameRestoreDnd && notifications && notifications.doNotDisturb) notifications.setDoNotDisturb(false)
      gameRestoreAwake = false
      gameRestoreDnd = false
    }
  }
  function refreshRecording() { if(!recordingRead.running)recordingRead.running=true }
  function toggleIdle() { if(idle)idle.setIdleEnabled(state.awake) }
  function toggleNight() { if(night)night.setNightlight(!state.night) }
  function toggleDnd() { if(notifications)notifications.setDoNotDisturb(!state.dnd) }
  function record() {
    if(recordAction.running)return
    recordAction.command=recording ? ["omarchy","screenrecord","--stop-recording"]:["omarchy-menu","toggle","trigger.capture.screenrecord"]
    recordAction.running=true
  }
  function apply(line) {
    if(line.length>65536)return
    try {
      var data=JSON.parse(line)
      if(data.event==="trayPixmap" && typeof data.identity==="string" && data.identity.length<=256) {
        var key="item:"+data.identity
        if(trayPixmapPending[key]!==data.request)return
        delete trayPixmapPending[key]
        var pixmaps={};for(var entry in trayPixmapSources)pixmaps[entry]=trayPixmapSources[entry]
        pixmaps[key]={request:data.request,source:typeof data.source==="string" && data.source.indexOf("file://")===0?data.source:""}
        trayPixmapSources=pixmaps
        if(pixmaps[key].source!=="")liveTrayFrames++
      } else if(data.event==="trayIcon" && typeof data.icon==="string" && data.icon.length<=4096 && trayIconPending[data.icon]) {
        delete trayIconPending[data.icon]
        var icons={},keys=Object.keys(trayIconSources)
        for(var i=0;i<keys.length;i++)icons[keys[i]]=trayIconSources[keys[i]]
        icons[data.icon]=typeof data.source==="string" && data.source.indexOf("file://")===0?data.source:""
        trayIconSources=icons
      } else if(data.event==="capabilities") {
        var next={};for(var key in data.values)if(["btop","htop","top","nvtop","cava","nvidia-smi"].indexOf(key)>=0)next[key]=data.values[key]===true
        capabilities=next
      } else if(data.event==="settings") {
        var wasReady=settingsReady
        settings=data.values;settingsReady=true;settingsError=false
        if(wasReady)savedAt=Date.now()
        else if(hardwarePaused)syncGameModeDesktop(true)
        syncWorker();if(musicOpen)requestArt()
      } else if(data.event==="gameMode") {
        gameModeInfo=({active:data.active===true,tweaks:Array.isArray(data.tweaks)?data.tweaks:[],powerProfile:String(data.powerProfile||""),hyprApplied:data.hyprApplied===true,eppCount:Number(data.eppCount)||0})
      } else if(data.event==="settingsError")settingsError=true
      else if(data.event==="hardware") {
        fastState=data.status;fastRequests=Number(data.count)||0
        if(data.status==="ok"){
          hardware=Model.hardware(hardware,data.data);fastAt=Date.now()
          if(hardware.cpu>=0)cpuHistory=pushHistory(cpuHistory,hardware.cpu)
          if(hardware.ram>=0)ramHistory=pushHistory(ramHistory,hardware.ram)
        }
      } else if(data.event==="gpu") {
        gpuState=data.status;gpuRequests=Number(data.count)||0
        gpuVendor=data.data && typeof data.data.vendor==="string"?data.data.vendor.slice(0,32):""
        gpuDevice=data.data && typeof data.data.device==="string"?data.data.device.slice(0,32):""
        if(data.status==="ok"){
          gpu=Model.gpu(data.data);gpuAt=Date.now()
          if(gpu.gpu>=0)gpuHistory=pushHistory(gpuHistory,gpu.gpu)
        }
        else gpu=({available:false,gpu:-1,temperature:-1})
      } else if(data.event==="details") {
        detailsStatus=data.status||"error"
        if(data.status==="ok") {
          if(data.cpu)detailsCpu=data.cpu
          if(data.gpu)detailsGpu=data.gpu
        }
      } else if(data.event==="art" && data.request===artRequest) {
        artSource=typeof data.source==="string" && data.source.indexOf("file://")===0 ? data.source:"";artState=data.status
      } else if(data.event==="spectrum" && Array.isArray(data.bars) && data.bars.length===16) {
        spectrum=data.bars.map(function(v){return Math.max(0,Math.min(1,Number(v)||0))});spectrumState=data.status
      }
    } catch(e){}
  }
  onHardwarePausedChanged: { hardware=Model.resetBaseline(hardware);syncGameModeDesktop(hardwarePaused);syncWorker() }
  onVisualizerWantedChanged: send({command:"visualizer",enabled:visualizerWanted})
  onStatsOpenChanged: { if(!statsOpen){statsFrozen=false;detailsStatus="idle"} syncWorker() }
  onDetailsWantedChanged: syncWorker()
  onMusicOpenChanged: { if(musicOpen)requestArt();else {send({command:"artCancel"});artSource="";artState="none";artRequest=""} }
  onTrackArtChanged: { if(musicOpen)requestArt() }

  Process {
    id:worker
    command:["python","-B","-u",Qt.resolvedUrl("worker.py").toString().replace("file://","")]
    stdinEnabled:true
    running:true
    stdout:SplitParser { onRead:function(line){root.apply(line)} }
    onStarted: { root.trayIconPending=({});root.trayIconSources=({});root.trayPixmapPending=({});root.trayPixmapSources=({});root.syncWorker() }
    onExited: { root.fastState="error";root.gpuState="error";root.restartCount++;restart.interval=Math.min(30000,1000*Math.pow(2,Math.min(5,root.restartCount)));restart.restart() }
  }
  Timer { id:restart;onTriggered:worker.running=true }
  Timer { interval:30000; running:worker.running; onTriggered:root.restartCount=0 }
  Timer { interval:3000;running:(root.fastWanted || root.gpuWanted) && !root.hardwarePaused;repeat:true;onTriggered:root.now=Date.now() }
  Process { id:recordingRead;command:["omarchy-capture-screenrecording","--status"];onExited:function(code){root.recording=code===0} }
  Process { id:recordAction;onExited:Qt.callLater(root.refreshRecording) }
  Timer { interval:20000;running:root.settings.showIndicators && !root.hardwarePaused;repeat:true;triggeredOnStart:true;onTriggered:root.refreshRecording() }
  ShellIpc {
    target:"dwm.bar"
    function telemetry():string {return JSON.stringify({fastWanted:root.fastWanted,gpuWanted:root.gpuWanted,hardwarePaused:root.hardwarePaused,gameMode:root.hardwarePaused,gameModeInfo:root.gameModeInfo,fastRequests:root.fastRequests,gpuRequests:root.gpuRequests,cpu:root.hardware.cpu,ram:root.hardware.ram,gpu:root.gpu.gpu,temperature:root.gpu.temperature,volume:root.volumePercent,hardwareStatus:root.hardwareStatus,gpuStatus:root.gpuStatus,visualizer:root.spectrumState,artwork:root.artState,musicOpen:root.musicOpen,liveTrayFrames:root.liveTrayFrames,capabilities:root.capabilities,gpuVendor:root.gpuVendor,gpuDevice:root.gpuDevice,backendRunning:worker.running})}
    function refresh():void{root.refreshHardware()}
    function preferences():string{return JSON.stringify(root.settings)}
    function reloadSettings():void{root.send({command:"reload"})}
  }
}
