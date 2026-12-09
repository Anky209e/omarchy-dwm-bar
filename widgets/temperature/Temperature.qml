import QtQuick
import Quickshell
import qs.Commons
import qs.Commons as Commons
import qs.Ui
import "../../ui" as Ui

BarWidget {
  id: root
  moduleName: "dwm.temperature"
  property QtObject telemetry: null
  property bool opened: false
  property string activeSection: "gpu"
  readonly property string monitorName:root.QsWindow.window && root.QsWindow.window.screen?root.QsWindow.window.screen.name:""
  readonly property string rawSensorStatus:telemetry?(telemetry.gpuState==="ok" && telemetry.gpu.temperature<0?"missing":telemetry.gpuState):"loading"
  readonly property string sensorStatus:telemetry?(telemetry.gpuStatus==="ok" && telemetry.gpu.temperature<0?"missing":telemetry.gpuStatus):"loading"
  visible:!telemetry || (telemetry.modeFor(monitorName)==="full" && telemetry.settings.showTemperature)
  readonly property int temperature: telemetry ? telemetry.gpu.temperature : -1
  readonly property bool hardwarePaused: !!telemetry && telemetry.hardwarePaused
  readonly property string statusCode: {
    var activeStatus = sensorStatus === "paused" ? (temperature >= 0 ? "ok" : rawSensorStatus) : sensorStatus
    if (sensorStatus === "paused" && temperature < 0 && (rawSensorStatus === "loading" || rawSensorStatus === "ok")) return "PAU"
    return activeStatus==="sleep"?"SLP":activeStatus==="error"?"ERR":activeStatus==="missing" || activeStatus==="unknown"?"N/A":activeStatus==="stale"?"…":temperature<0?"—":""
  }
  implicitWidth: root.vertical ? barSize : button.implicitWidth
  implicitHeight: root.vertical ? button.implicitHeight : barSize
  readonly property var themePalette: telemetry ? telemetry.themePalette : ({green:Commons.Color.accent,blue:Commons.Color.accent,magenta:Commons.Color.accent,cyan:Commons.Color.accent,yellow:Commons.Color.accent,red:Commons.Color.urgent,muted:Commons.Color.bar.text})
  Commons.Translations { id: strings; directory: Qt.resolvedUrl("i18n") }
  FontMetrics { id: metrics; font.family: root.bar ? root.bar.fontFamily : Style.font.family; font.pixelSize: Style.font.body }
  function open() { activeSection = "gpu"; opened = true }
  function close() { opened = false }
  function closeForPopoutSwitch() { close() }
  onOpenedChanged: if (telemetry) telemetry.setStatsOpen(monitorName, opened)
  onVisibleChanged: if (!visible) close()
  Component.onDestruction: if (telemetry) telemetry.setStatsOpen(monitorName, false)
  function toggleStatsPanel() {
    var items = root.bar && typeof root.bar.moduleWidgets === "function" ? root.bar.moduleWidgets("dwm.status") : []
    for (var i = 0; i < items.length; i++) {
      if (items[i] && items[i].monitorName === root.monitorName && items[i].visible && items[i].statsTriggerEnabled && typeof items[i].toggleSection === "function") {
        root.close()
        items[i].toggleSection("gpu")
        return
      }
    }
    root.opened = !root.opened
  }
  WidgetButton {
    id: button
    bar: root.bar
    fixedWidth: root.vertical ? root.barSize : Math.ceil(metrics.advanceWidth(strings.t("temperature").arg(Commons.I18n.formatNumber(100)))) + Style.space(2)
    fixedHeight: root.vertical ? Style.space(28) : root.barSize
    horizontalMargin: 1
    pressScale: 1
    labelVisible: !root.vertical
    text: root.statusCode ? (root.statusCode==="—"?strings.t("unavailable"):strings.t("stateValue").arg(root.statusCode)) : strings.t("temperature").arg(Commons.I18n.formatNumber(root.temperature))
    foreground: root.sensorStatus==="error"?themePalette.red:root.sensorStatus!=="ok" || root.temperature<0?themePalette.muted : root.temperature >= (root.telemetry?root.telemetry.settings.tempHot:85) ? themePalette.red : root.temperature >= (root.telemetry?root.telemetry.settings.tempWarm:75) ? themePalette.yellow : themePalette.cyan
    tooltipText: strings.t("state."+root.sensorStatus)
    onPressed: function(mouseButton) {
      if (mouseButton === Qt.RightButton) { if (root.telemetry) root.telemetry.refreshHardware() }
      else if (mouseButton === Qt.MiddleButton) { if (root.telemetry) root.telemetry.launchMonitor(true) }
      else root.toggleStatsPanel()
    }
    Column {
      visible: root.vertical
      anchors.centerIn: parent
      width: parent.width - Style.space(2)
      spacing: 0
      Text {
        width: parent.width
        horizontalAlignment: Text.AlignHCenter
        textFormat: Text.PlainText
        text: "TMP"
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
        text: root.statusCode ? root.statusCode : Commons.I18n.formatNumber(root.temperature) + "°"
        font.family: root.bar ? root.bar.fontFamily : Style.font.family
        font.pixelSize: Math.max(8, Math.round(Style.font.caption * 0.85))
        color: button.foreground
      }
    }
  }
  Ui.StatsPanel {
    anchorItem: button
    bar: root.bar
    telemetry: root.telemetry
    opened: root.opened
    section: root.activeSection
    onSectionSelected: function(nextSection) { root.activeSection = nextSection }
    onCloseRequested: root.close()
  }
}
