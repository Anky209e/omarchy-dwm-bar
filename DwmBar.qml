import QtQuick
import Quickshell
import Quickshell.Hyprland
import qs.Commons
import "services" as Services
import "services/LayoutModel.js" as LayoutModel
import "ui" as Ui
import "file:/usr/share/omarchy/shell/plugins/bar" as OmarchyBar
import "file:/usr/share/omarchy/shell/plugins/bar/BarModel.js" as NativeBarModel
import "widgets/workspaces" as Tags
import "widgets/music" as Music
import "widgets/status" as Status
import "widgets/temperature" as Temperature
import "widgets/indicators" as Indicators
import "widgets/divider" as Divider
import "widgets/tray" as Tray

// Reuse the installed shell's bar host and native panels. Only this root
// manifest is installed; all other components below are private QML widgets.
OmarchyBar.Bar {
  id: root
  property var inheritedRegistry: null
  Services.Telemetry {
    id: sharedTelemetry
    extraCount:root.configuredExtras.length
    shell: root.shell
    clockAvailable: !root.inheritedRegistry || Object.keys(root.inheritedRegistry.widgets || {}).length === 0 || !!root.nativeComponent("omarchy.clock")
  }

  Component { id: tags; Tags.Workspaces { telemetry: sharedTelemetry } }
  Component { id: music; Music.Music { telemetry: sharedTelemetry } }
  Component { id: status; Status.Status { telemetry: sharedTelemetry } }
  Component { id: temperature; Temperature.Temperature { telemetry: sharedTelemetry } }
  Component { id: indicators; Indicators.Indicators { telemetry: sharedTelemetry } }
  Component { id: divider; Divider.Divider { telemetry: sharedTelemetry } }
  Component { id: tray; Tray.Tray { telemetry: sharedTelemetry } }

  Component { id: overflow; Ui.Overflow { telemetry:sharedTelemetry; barRoot: root; pluginEntries:root.configuredExtras; onLaunch:function(id,monitor){var items=root.moduleWidgets(id);for(var i=0;i<items.length;i++)if(items[i].monitorName===monitor){items[i].open();return}} } }
  Component { id: settings; Ui.Settings { telemetry: sharedTelemetry; barRoot: root; pluginEntries:root.configuredExtras } }
  Component { id: clock; Ui.NativeSlot { bar: root; telemetry: sharedTelemetry; role:"clock"; sourceComponent: root.nativeComponent("omarchy.clock") } }
  Component { id: network; Ui.NativeSlot { bar: root; telemetry: sharedTelemetry; sourceComponent: root.nativeComponent("omarchy.network") } }
  Component { id: bluetooth; Ui.NativeSlot { bar: root; telemetry: sharedTelemetry; sourceComponent: root.nativeComponent("omarchy.bluetooth") } }
  Component { id: audio; Ui.NativeSlot { bar: root; telemetry: sharedTelemetry; sourceComponent: root.nativeComponent("omarchy.audio") } }
  Component { id: power; Ui.NativeSlot { bar: root; telemetry: sharedTelemetry; sourceComponent: root.nativeComponent("omarchy.power") } }
  Component { id: keyboard; Ui.NativeSlot { bar: root; telemetry: sharedTelemetry; sourceComponent: root.nativeComponent("omarchy.keyboard-layout") } }
  Component { id: pluginWidget; Ui.NativeSlot { telemetry: sharedTelemetry; role:"plugins"; sourceComponent: root.nativeComponent(moduleName) } }
  readonly property var configuredExtras: LayoutModel.configuredExtras(barConfig.layout, inheritedRegistry ? inheritedRegistry.widgets : {})
  property string extrasSignature: ""
  onConfiguredExtrasChanged: {
    var nextSig = JSON.stringify(configuredExtras)
    if (nextSig === extrasSignature) return
    extrasSignature = nextSig
    applyBarConfig()
  }
  readonly property var nativeComponents: ({"omarchy.clock":clock,"omarchy.network":network,"omarchy.bluetooth":bluetooth,"omarchy.audio":audio,"omarchy.power":power,"omarchy.keyboard-layout":keyboard})
  readonly property var nativeFallbackPaths: ({
    "omarchy.clock": "/shell/plugins/panels/clock/BarWidget.qml",
    "omarchy.network": "/shell/plugins/panels/network/Panel.qml",
    "omarchy.bluetooth": "/shell/plugins/panels/bluetooth/Panel.qml",
    "omarchy.audio": "/shell/plugins/panels/audio/Panel.qml",
    "omarchy.power": "/shell/plugins/panels/power/Panel.qml",
    "omarchy.keyboard-layout": "/shell/plugins/bar/widgets/KeyboardLayout.qml"
  })
  property var fallbackComponents: ({})
  property var retiredFallbackComponents: ([])
  property bool fallbackSyncQueued: false
  // Wait until configureBar() populates inheritedRegistry/omarchyPath before
  // compiling fallbacks, and retire swapped-out components asynchronously so a
  // NativeSlot Loader never loses its QQmlComponent mid-transition.
  function scheduleFallbackSync() {
    if (fallbackSyncQueued) return
    fallbackSyncQueued = true
    Qt.callLater(runScheduledFallbackSync)
  }
  function runScheduledFallbackSync() {
    fallbackSyncQueued = false
    ensureFallbackComponents()
  }
  function destroyRetiredFallbacks() {
    var list = retiredFallbackComponents
    retiredFallbackComponents = ([])
    for (var i = 0; i < list.length; i++) {
      if (list[i]) list[i].destroy()
    }
  }
  Timer {
    id: retireFallbackTimer
    interval: 250
    repeat: false
    onTriggered: root.destroyRetiredFallbacks()
  }
  function ensureFallbackComponents() {
    var base = "file:" + String(root.omarchyPath || "/usr/share/omarchy").replace(/\/+$/, "")
    var changed = false
    var next = ({})
    for (var existing in fallbackComponents) next[existing] = fallbackComponents[existing]
    var retired = []
    for (var name in nativeFallbackPaths) {
      var hosted = inheritedRegistry && inheritedRegistry.widgets && inheritedRegistry.widgets[name] && inheritedRegistry.widgets[name].component
      if (hosted) {
        if (next[name]) { retired.push(next[name]); delete next[name]; changed = true }
        continue
      }
      if (!next[name]) {
        var comp = Qt.createComponent(base + nativeFallbackPaths[name])
        if (comp && comp.status === Component.Ready) {
          next[name] = comp
          changed = true
        } else if (comp) {
          if (comp.status === Component.Error) console.warn("DwmBar fallback widget failed:", name, comp.errorString())
          comp.destroy()
        }
      }
    }
    if (changed) fallbackComponents = next
    if (retired.length > 0) {
      retiredFallbackComponents = retiredFallbackComponents.concat(retired)
      retireFallbackTimer.restart()
    }
  }
  onInheritedRegistryChanged: scheduleFallbackSync()
  onOmarchyPathChanged: scheduleFallbackSync()
  Connections {
    target: root.inheritedRegistry
    ignoreUnknownSignals: true
    function onWidgetsChanged() { root.scheduleFallbackSync() }
    function onRevisionChanged() { root.scheduleFallbackSync() }
  }
  Component.onDestruction: {
    retireFallbackTimer.stop()
    destroyRetiredFallbacks()
    for (var name in fallbackComponents) if (fallbackComponents[name]) fallbackComponents[name].destroy()
    fallbackComponents = ({})
  }
  function nativeComponent(name) {
    var reg = inheritedRegistry
    var rev = reg ? reg.revision : 0
    var widgets = reg ? reg.widgets : null
    var fb = fallbackComponents[name] || null
    if (rev >= 0 && widgets && widgets[name] && widgets[name].component)
      return widgets[name].component
    return fb
  }
  function thicknessFor(screen) {
    if(screen && sharedTelemetry.modeFor(screen.name)==="hidden")return 0
    if(root.vertical || !screen)return root.barSize
    return Math.max(root.barSize, NativeBarModel.notchFloor(root.displayCutouts,root.position,screen.name,screen.width,screen.height,screen.devicePixelRatio,root.panelModeFor(screen),Style.bar.notchHeight))
  }
  function pickTarget(id, fallbackFirst) {
    var items=root.moduleWidgets(id),focused=Hyprland.focusedMonitor,firstVisible=null
    for(var i=0;i<items.length;i++){
      if(!items[i].visible)continue
      if(!firstVisible)firstVisible=items[i]
      if(!focused || items[i].monitorName===focused.name)return items[i]
    }
    if(firstVisible)return firstVisible
    return fallbackFirst && items.length ? items[0] : null
  }
  ShellIpc {
    target:"dwm.bar.ui"
    function control(id:string):bool {
      var allowed=["omarchy.network","omarchy.bluetooth","omarchy.audio","omarchy.power","omarchy.agents","omarchy.keyboard-layout"]
      for(var n=0;n<root.configuredExtras.length;n++)allowed.push(root.configuredExtras[n].id)
      if(allowed.indexOf(id)<0)return false
      var target=root.pickTarget(id,false)
      if(!target)return false
      target.open();return true
    }
    function overflow():void {
      var target=root.pickTarget("dwm.overflow",false)
      if(target)target.open()
    }
    function state():string {
      var result=[]
      var ids=["dwm.settings","dwm.music","dwm.overflow","dwm.status"]
      for(var n=0;n<ids.length;n++) {
        var id=ids[n],items=root.moduleWidgets(id)
        for(var i=0;i<items.length;i++)result.push({id:id,monitor:items[i].monitorName,opened:items[i].opened})
      }
      return JSON.stringify(result)
    }
    function settings():void {
      var target=root.pickTarget("dwm.settings",true)
      if(target)target.open()
    }
    function close():void {
      var ids=["dwm.music","dwm.settings","dwm.overflow","dwm.status","dwm.temperature"]
      for(var n=0;n<ids.length;n++){var items=root.moduleWidgets(ids[n]);for(var i=0;i<items.length;i++)items[i].close()}
    }
    function music():void {
      var target=root.pickTarget("dwm.music",true)
      if(target)target.open()
    }
    function stats():void {
      var target=root.pickTarget("dwm.status",false) || root.pickTarget("dwm.temperature",true)
      if(target) {
        if (target.opened) target.close()
        else target.open()
      }
    }
    function pauseSensors():void {
      sharedTelemetry.save({pauseSensors: !sharedTelemetry.settings.pauseSensors})
    }
  }

  readonly property var internalComponents: ({
    "dwm.workspaces": tags,
    "dwm.music": music,
    "dwm.status": status,
    "dwm.temperature": temperature,
    "dwm.indicators": indicators,
    "dwm.divider": divider,
    "dwm.tray": tray,
    "dwm.overflow":overflow,
    "dwm.settings":settings
  })

  QtObject {
    id: bundledRegistry
    readonly property int revision: root.inheritedRegistry ? root.inheritedRegistry.revision : 0
    readonly property var widgets: {
      var result = {}
      var nativeWidgets = root.inheritedRegistry ? root.inheritedRegistry.widgets : {}
      for (var name in nativeWidgets) result[name] = nativeWidgets[name]
      for (var nativeName in root.nativeComponents) {
        if(nativeWidgets[nativeName] || root.fallbackComponents[nativeName]) {
          var meta = nativeWidgets[nativeName] ? nativeWidgets[nativeName].metadata : ({firstParty: true})
          result[nativeName]={component:root.nativeComponents[nativeName],metadata:meta}
        }
      }
      for (var i = 0; i < root.configuredExtras.length; i++) {
        var pluginId = root.configuredExtras[i].id
        if(nativeWidgets[pluginId])result[pluginId] = {component:pluginWidget,metadata:nativeWidgets[pluginId].metadata}
      }
      for (var localName in root.internalComponents)
        result[localName] = {component: root.internalComponents[localName], metadata: {firstParty: false}}
      return result
    }
    function metadataFor(name) { return widgets[name] ? widgets[name].metadata : null }
  }

  function bindRegistry() {
    if (barWidgetRegistry === bundledRegistry) return
    inheritedRegistry = barWidgetRegistry
    barWidgetRegistry = bundledRegistry
  }
  onBarWidgetRegistryChanged: bindRegistry()

  function setBarBackground(look) {
    var next = (look === "opaque" || look === "glassy" || look === "none") ? look : "opaque"
    if (root.shell && typeof root.shell.mutateShellConfig === "function") {
      root.shell.mutateShellConfig(function(config) {
        if (!config.bar || typeof config.bar !== "object" || Array.isArray(config.bar)) config.bar = {}
        config.bar.background = next
        delete config.bar.transparent
      })
    } else {
      Quickshell.execDetached(["omarchy-bar", "background", next])
    }
  }

  // The shell injects the previous bar configuration when enabling this
  // plugin. Respect its background preference, but supply our own complete
  // layout without modifying shell.json or installing companion plugins.
  function applyBarConfig() {
    var config = barConfig || {}
    position = normalizePosition(config.position)
    var look = config.background || "opaque"
    setRequestedTransparency(look === "none")
    if (look !== "none") glassy = look === "glassy"
    if (look !== glassSyncedLook) {
      glassSyncedLook = look
      Util.execDetached("omarchy-bar sync-glass")
    }
    layoutConfig = normalizeLayout({
      left: [{id: "dwm.workspaces"}, {id: "dwm.music"}],
      centerBegin: [], center: [], centerEnd: [], tray: [],
      right: [
        {id: "dwm.status"}, {id: "dwm.divider",role:"status"},
        {id: "dwm.temperature"}, {id: "dwm.divider",role:"temperature"},
        {id: "omarchy.clock", format: "ddd dd MMM HH:mm", formatAlt: "dd MMM yyyy", showNextUp: false},
        {id: "dwm.divider"}, {id: "dwm.indicators"},
        {id: "omarchy.network"}, {id: "omarchy.bluetooth"},
        {id: "omarchy.audio"}, {id: "omarchy.power"},
        {id: "omarchy.keyboard-layout"}
      ].concat(configuredExtras, [{id:"dwm.tray"}, {id:"dwm.overflow"}, {id:"dwm.settings"}])
    })
    barConfigSerial++
  }
  Component.onCompleted: {
    bindRegistry()
    scheduleFallbackSync()
    applyBarConfig()
  }
}
