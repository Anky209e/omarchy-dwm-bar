import QtQuick
import Quickshell
import qs.Commons
import qs.Commons as Commons
import qs.Ui

BarWidget {
  id: root
  moduleName: "dwm.temperature"
  property QtObject telemetry: null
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
  implicitWidth: button.implicitWidth
  implicitHeight: barSize
  readonly property var themePalette: telemetry ? telemetry.themePalette : ({green:Commons.Color.accent,blue:Commons.Color.accent,magenta:Commons.Color.accent,cyan:Commons.Color.accent,yellow:Commons.Color.accent,red:Commons.Color.urgent,muted:Commons.Color.bar.text})
  Commons.Translations { id: strings; directory: Qt.resolvedUrl("i18n") }
  FontMetrics { id: metrics; font.family: root.bar ? root.bar.fontFamily : Style.font.family; font.pixelSize: Style.font.body }
  WidgetButton {
    id: button
    bar: root.bar
    fixedWidth: Math.ceil(metrics.advanceWidth(strings.t("temperature").arg(Commons.I18n.formatNumber(100)))) + Style.space(2)
    fixedHeight: root.barSize
    horizontalMargin: 1
    pressScale: 1
    text: root.statusCode ? (root.statusCode==="—"?strings.t("unavailable"):strings.t("stateValue").arg(root.statusCode)) : strings.t("temperature").arg(Commons.I18n.formatNumber(root.temperature))
    foreground: root.sensorStatus==="error"?themePalette.red:root.sensorStatus!=="ok" || root.temperature<0?themePalette.muted : root.temperature >= (root.telemetry?root.telemetry.settings.tempHot:85) ? themePalette.red : root.temperature >= (root.telemetry?root.telemetry.settings.tempWarm:75) ? themePalette.yellow : themePalette.cyan
    tooltipText: strings.t("state."+root.sensorStatus)
    onPressed: function(button) {
      if (button === Qt.RightButton) { if (root.telemetry) root.telemetry.refreshHardware() }
      else if(root.telemetry)root.telemetry.launchMonitor(true)
    }
  }
}
