import QtQuick
import Quickshell
import qs.Commons
import qs.Commons as Commons
import qs.Ui
import "../../ui" as Ui

BarWidget {
  id: root
  moduleName: "dwm.status"
  property QtObject telemetry: null
  property bool opened: false
  property string activeSection: "cpu"
  readonly property string monitorName:root.QsWindow.window && root.QsWindow.window.screen?root.QsWindow.window.screen.name:""
  readonly property var prefs:telemetry?telemetry.settings:({showCpu:true,showRam:true,showGpu:true,showVolume:true,cpuWarn:90,ramWarn:90,gpuWarn:95})
  readonly property bool statsTriggerEnabled: !telemetry || prefs.showCpu || prefs.showRam || prefs.showGpu
  visible:!telemetry || (telemetry.modeFor(monitorName)==="full" && (prefs.showCpu || prefs.showRam || prefs.showGpu || prefs.showVolume))
  readonly property string fastStatus:telemetry?telemetry.hardwareStatus:"loading"
  readonly property string rawFastStatus:telemetry?telemetry.fastState:"loading"
  readonly property string rawGpuStatus:telemetry?(telemetry.gpuState==="ok" && telemetry.gpu.gpu<0?"missing":telemetry.gpuState):"loading"
  readonly property string gpuStatus:telemetry?(telemetry.gpuStatus==="ok" && telemetry.gpu.gpu<0?"missing":telemetry.gpuStatus):"loading"
  function stateCode(status) {
    return status==="error"?"ERR":status==="sleep"?"SLP":status==="missing" || status==="unknown"?"N/A":status==="stale"?"…":""
  }
  function valueText(key,value,status,rawStatus){
    var code=status==="paused"?(value>=0?"":stateCode(rawStatus)||"PAU"):(stateCode(status)||(value<0?"—":""))
    return code?strings.t("sensorState").arg(strings.t("label."+key)).arg(code):strings.t(key).arg(Commons.I18n.formatNumber(value))
  }
  function shortValue(value,status,rawStatus){
    var code=status==="paused"?(value>=0?"":stateCode(rawStatus)||"PAU"):(stateCode(status)||(value<0?"—":""))
    return code?code:Commons.I18n.formatNumber(value)+"%"
  }
  function statusHint(status){return strings.t("state."+status)}
  readonly property int cpu: telemetry ? telemetry.hardware.cpu : -1
  readonly property int ram: telemetry ? telemetry.hardware.ram : -1
  readonly property bool gpuAvailable: !!telemetry && telemetry.gpu.available
  readonly property int gpu: telemetry ? telemetry.gpu.gpu : -1
  readonly property bool muted: !!telemetry && telemetry.muted
  readonly property string volume: telemetry && telemetry.volumePercent >= 0 ? Commons.I18n.formatNumber(telemetry.volumePercent) + "%" : "—"
  readonly property bool hardwarePaused: !!telemetry && telemetry.hardwarePaused
  implicitWidth: root.vertical ? barSize : blocks.implicitWidth
  implicitHeight: root.vertical ? blocks.implicitHeight : barSize
  readonly property var themePalette: telemetry ? telemetry.themePalette : ({green:Commons.Color.accent,blue:Commons.Color.accent,magenta:Commons.Color.accent,cyan:Commons.Color.accent,yellow:Commons.Color.accent,red:Commons.Color.urgent,muted:Commons.Color.bar.text})
  Commons.Translations { id: strings; directory: Qt.resolvedUrl("i18n") }
  property real volWheelAccumulator: 0
  function open(section) {
    if (section) activeSection = section
    opened = true
  }
  function close() { opened = false }
  function closeForPopoutSwitch() { close() }
  function toggleSection(section) {
    if (opened && activeSection === section) opened = false
    else {
      activeSection = section
      opened = true
    }
  }
  onOpenedChanged: if (telemetry) telemetry.setStatsOpen(monitorName, opened)
  onVisibleChanged: if (!visible) close()
  Component.onDestruction: if (telemetry) telemetry.setStatsOpen(monitorName, false)
  function monitor(button, section, program) {
    if (button === Qt.RightButton) { if (telemetry) telemetry.refreshHardware() }
    else if (button === Qt.MiddleButton) { if (telemetry) telemetry.launchMonitor(program === "nvtop") }
    else toggleSection(section)
  }

  FontMetrics {
    id: blockMetrics
    font.family: root.bar ? root.bar.fontFamily : Style.font.family
    font.pixelSize: Style.font.body
  }
  component Block: WidgetButton {
    property string reservedText: "|"
    property string caption: ""
    property string reading: ""
    fixedWidth: root.vertical ? root.barSize : Math.ceil(blockMetrics.advanceWidth(reservedText)) + Style.space(2)
    fixedHeight: root.vertical ? Style.space(28) : root.barSize
    bar: root.bar
    horizontalMargin: 1
    labelVisible: !root.vertical
    pressable: true
    pressScale: 1
    foreground: Commons.Color.bar.text
    Column {
      visible: root.vertical && parent.caption !== ""
      anchors.centerIn: parent
      width: parent.width - Style.space(2)
      spacing: 0
      Text {
        width: parent.width
        horizontalAlignment: Text.AlignHCenter
        textFormat: Text.PlainText
        text: parent.parent.caption
        font.family: root.bar ? root.bar.fontFamily : Style.font.family
        font.pixelSize: Math.max(7, Math.round(Style.font.caption * 0.78))
        color: Commons.Color.bar.text
        opacity: 0.65
      }
      Text {
        width: parent.width
        horizontalAlignment: Text.AlignHCenter
        textFormat: Text.PlainText
        elide: Text.ElideRight
        text: parent.parent.reading
        font.family: root.bar ? root.bar.fontFamily : Style.font.family
        font.pixelSize: Math.max(8, Math.round(Style.font.caption * 0.85))
        color: parent.parent.foreground
      }
    }
  }
  Grid {
    id: blocks
    columns: root.vertical ? 1 : 7
    layoutDirection: Commons.I18n.rightToLeft ? Qt.RightToLeft : Qt.LeftToRight
    Block {
      visible:root.prefs.showCpu
      reservedText: strings.t("cpu").arg(Commons.I18n.formatNumber(100))
      caption: strings.t("label.cpu")
      reading: root.shortValue(root.cpu,root.fastStatus,root.rawFastStatus)
      text: root.valueText("cpu",root.cpu,root.fastStatus,root.rawFastStatus)
      foreground: root.fastStatus==="error" ? themePalette.red : root.fastStatus!=="ok" ? themePalette.muted : root.cpu >= root.prefs.cpuWarn ? themePalette.red : themePalette.green
      tooltipText: root.statusHint(root.fastStatus)
      onPressed: function(button) { root.monitor(button, "cpu", "btop") }
    }
    Block { visible:!root.vertical && root.prefs.showCpu && (root.prefs.showRam || root.prefs.showGpu || root.prefs.showVolume); text:"|";interactive:false;fixedWidth:Style.space(4);horizontalMargin:0;opacity:0.3 }
    Block {
      visible:root.prefs.showRam
      reservedText: strings.t("ram").arg(Commons.I18n.formatNumber(100))
      caption: strings.t("label.ram")
      reading: root.shortValue(root.ram,root.fastStatus,root.rawFastStatus)
      text: root.valueText("ram",root.ram,root.fastStatus,root.rawFastStatus)
      foreground: root.fastStatus==="error" ? themePalette.red : root.fastStatus!=="ok" ? themePalette.muted : root.ram >= root.prefs.ramWarn ? themePalette.red : themePalette.blue
      tooltipText: root.statusHint(root.fastStatus)
      onPressed: function(button) { root.monitor(button, "ram", "btop") }
    }
    Block { visible:!root.vertical && root.prefs.showRam && (root.prefs.showGpu || root.prefs.showVolume); text:"|";interactive:false;fixedWidth:Style.space(4);horizontalMargin:0;opacity:0.3 }
    Block {
      visible:root.prefs.showGpu
      reservedText: strings.t("gpu").arg(Commons.I18n.formatNumber(100))
      caption: strings.t("label.gpu")
      reading: root.shortValue(root.gpu,root.gpuStatus,root.rawGpuStatus)
      text: root.valueText("gpu",root.gpu,root.gpuStatus,root.rawGpuStatus)
      foreground: root.gpuStatus==="error" ? themePalette.red : root.gpuStatus!=="ok" || !root.gpuAvailable ? themePalette.muted : root.gpu >= root.prefs.gpuWarn ? themePalette.red : themePalette.magenta
      tooltipText: root.statusHint(root.gpuStatus)
      onPressed: function(button) { root.monitor(button, "gpu", "nvtop") }
    }
    Block { visible:!root.vertical && root.prefs.showGpu && root.prefs.showVolume; text:"|";interactive:false;fixedWidth:Style.space(4);horizontalMargin:0;opacity:0.3 }
    Block {
      visible:root.prefs.showVolume
      fixedWidth: root.vertical ? root.barSize : Math.ceil(Math.max(blockMetrics.advanceWidth(strings.t("volume").arg("100%")), blockMetrics.advanceWidth(strings.t("volume").arg(strings.t("muted"))))) + Style.space(2)
      caption: "VOL"
      reading: root.muted ? strings.t("muted") : root.volume
      text: strings.t("volume").arg(root.muted ? strings.t("muted") : root.volume)
      foreground: root.muted ? themePalette.muted : themePalette.cyan
      tooltipText: strings.t("volumeHint")
      onPressed: function(button) {
        if (button === Qt.RightButton) Quickshell.execDetached(["wpctl", "set-mute", "@DEFAULT_AUDIO_SINK@", "toggle"])
        else Quickshell.execDetached(["omarchy-shell", "shell", "toggle", "omarchy.audio"])
      }
      onWheelMoved: function(delta) {
        var wheel = Util.wheelSteps(root.volWheelAccumulator, delta)
        root.volWheelAccumulator = wheel.remainder
        if (wheel.steps === 0) return
        var pct = Math.min(100, Math.abs(wheel.steps) * 5) + "%" + (wheel.steps > 0 ? "+" : "-")
        Quickshell.execDetached(["wpctl", "set-volume", "-l", "1", "@DEFAULT_AUDIO_SINK@", pct])
      }
    }
  }
  Ui.StatsPanel {
    anchorItem: blocks
    bar: root.bar
    telemetry: root.telemetry
    opened: root.opened
    section: root.activeSection
    onSectionSelected: function(nextSection) { root.activeSection = nextSection }
    onCloseRequested: root.close()
  }
}
