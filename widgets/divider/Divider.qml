import QtQuick
import Quickshell
import qs.Commons
import qs.Commons as Commons
import qs.Ui

BarWidget {
  id:root
  property QtObject telemetry:null
  readonly property string monitorName:root.QsWindow.window && root.QsWindow.window.screen?root.QsWindow.window.screen.name:""
  readonly property string role:String(setting("role","clock"))
  readonly property bool statusVisible: !telemetry || telemetry.settings.showCpu || telemetry.settings.showRam || telemetry.settings.showGpu || telemetry.settings.showVolume
  readonly property bool tempVisible: !telemetry || telemetry.settings.showTemperature
  readonly property bool clockVisible: !telemetry || telemetry.clockAvailable
  readonly property bool cornerVisible: !telemetry || telemetry.settings.showIndicators || telemetry.settings.showConnections || telemetry.settings.showPlugins || telemetry.settings.showTray || telemetry.compactFor(monitorName)
  visible:!telemetry || (telemetry.modeFor(monitorName)==="full" && (
    (role==="clock" && clockVisible && cornerVisible)
    || (role==="temperature" && tempVisible && (clockVisible || cornerVisible))
    || (role==="status" && statusVisible && (tempVisible || clockVisible || cornerVisible))
  ))
  implicitWidth: root.vertical ? barSize : Style.space(5)
  implicitHeight: root.vertical ? Style.space(8) : barSize
  Text {
    visible: !root.vertical
    anchors.centerIn: parent
    textFormat: Text.PlainText
    text: "|"
    font.family: Style.font.family
    font.pixelSize: Style.font.body
    color: Commons.Color.bar.text
    opacity: 0.5
  }
  Rectangle {
    visible: root.vertical
    anchors.centerIn: parent
    width: Style.space(16)
    height: Math.max(1, Style.space(1))
    color: Commons.Color.bar.text
    opacity: 0.4
  }
}
