import QtQuick
import QtQuick.Controls as QQC
import Quickshell
import qs.Commons
import qs.Commons as Commons
import qs.Ui

BarWidget {
  id: root
  moduleName: "dwm.settings"
  property QtObject telemetry: null
  property var barRoot: null
  property bool opened: false
  property int page: 0
  property var pluginEntries: []
  property bool confirmReset: false
  property bool saveNotice: false
  readonly property string monitorName: root.QsWindow.window && root.QsWindow.window.screen ? root.QsWindow.window.screen.name : ""
  visible: !telemetry || telemetry.modeFor(monitorName) !== "hidden"
  readonly property int openPanelIndicatorWidth:Style.space(12)
  implicitWidth: root.vertical ? barSize : button.implicitWidth
  implicitHeight: barSize
  Commons.Translations { id: strings; directory: Qt.resolvedUrl("i18n") }
  Timer {
    id: saveToastTimer
    interval: 2400
    onTriggered: root.saveNotice = false
  }
  Timer {
    id: resetConfirmTimer
    interval: 4000
    onTriggered: root.confirmReset = false
  }
  Connections {
    target: root.telemetry
    function onSavedAtChanged() {
      if (root.opened && root.telemetry && root.telemetry.savedAt > 0) {
        root.saveNotice = true
        saveToastTimer.restart()
      }
    }
  }
  function open() { opened = true }
  function close() {
    opened = false
    confirmReset = false
    saveNotice = false
    saveToastTimer.stop()
    resetConfirmTimer.stop()
  }
  function stepPage(delta) {
    page = (page + delta + 3) % 3
    confirmReset = false
    resetConfirmTimer.stop()
  }
  function toggle(key) { var patch = {}; patch[key] = !telemetry.settings[key]; telemetry.save(patch) }
  function number(key, value) { var patch = {}; patch[key] = value; telemetry.save(patch) }
  function pluginLabel(id) {
    var hostBar = root.barRoot || root.bar
    var meta = hostBar && hostBar.barWidgetRegistry && hostBar.barWidgetRegistry.metadataFor ? hostBar.barWidgetRegistry.metadataFor(id) : null
    if (meta && meta.displayName) return String(meta.displayName)
    if (id === "omarchy.agents") return strings.t("agents")
    if (id === "crmne.hyprmoncfg") return strings.t("displays")
    return id
  }
  component Heading: Row {
    property string text: ""
    width: parent.width
    spacing: Style.space(6)
    Rectangle {
      width: Style.space(3)
      height: Style.space(11)
      anchors.verticalCenter: parent.verticalCenter
      radius: 0
      color: Commons.Color.accent
    }
    PlainLabel {
      anchors.verticalCenter: parent.verticalCenter
      text: parent.text
      font.pixelSize: Style.font.caption
      font.bold: true
      color: Commons.Color.accent
    }
  }
  WidgetButton {
    id: button
    bar: root.bar
    fixedWidth: root.vertical ? root.barSize : -1
    fixedHeight: root.barSize
    text: root.telemetry && root.telemetry.hardwarePaused ? "󰊗" : "󰒓"
    active: root.opened || (root.telemetry && root.telemetry.hardwarePaused)
    activeColor: Commons.Color.accent
    pressScale: 1
    tooltipText: strings.t("settings")
    onPressed: root.opened = !root.opened
  }
  KeyboardPanel {
    id: panel
    focusTarget: panel.loadedContent
    anchorItem: button
    owner: root
    bar: root.bar
    open: root.opened
    contentWidth: fittedContentWidth(Style.space(456))
    contentHeight: fittedContentHeight(panel.loadedContentHeight)
    content: Component {
    Column {
      id: column
      width: parent.width
      spacing: Style.space(10)
      Keys.onEscapePressed: root.close()
      Keys.onLeftPressed: root.stepPage(-1)
      Keys.onRightPressed: root.stepPage(1)
      Keys.onPressed: function(event) {
        if (event.key === Qt.Key_1) { root.page = 0; root.confirmReset = false; resetConfirmTimer.stop(); event.accepted = true }
        else if (event.key === Qt.Key_2) { root.page = 1; root.confirmReset = false; resetConfirmTimer.stop(); event.accepted = true }
        else if (event.key === Qt.Key_3) { root.page = 2; root.confirmReset = false; resetConfirmTimer.stop(); event.accepted = true }
      }
      Row {
        id: headerBar
        width: parent.width
        spacing: Style.space(6)
        PlainLabel {
          width: parent.width - saveBadge.width - closeSettingsBtn.width - (saveBadge.visible ? Style.space(12) : Style.space(6))
          anchors.verticalCenter: parent.verticalCenter
          text: strings.t("settings")
          font.pixelSize: Style.font.title
          font.bold: true
          elide: Text.ElideRight
        }
        Rectangle {
          id: saveBadge
          visible: root.saveNotice
          width: visible ? saveBadgeLabel.implicitWidth + Style.space(10) : 0
          height: Style.space(22)
          anchors.verticalCenter: parent.verticalCenter
          radius: 0
          border.width: 1
          border.color: Commons.Color.accent
          color: Qt.alpha(Commons.Color.accent, 0.14)
          PlainLabel {
            id: saveBadgeLabel
            anchors.centerIn: parent
            text: strings.t("saved")
            font.pixelSize: Style.font.caption
            color: Commons.Color.accent
          }
        }
        StateButton {
          id: closeSettingsBtn
          width: Style.space(32)
          height: Style.space(28)
          horizontalPadding: 0
          verticalPadding: 0
          iconText: "󰅖"
          tooltipText: strings.t("close")
          onClicked: root.close()
        }
      }
      Row {
        id: tabBar
        width: parent.width
        spacing: Style.space(6)
        Repeater {
          model: ["[1] " + strings.t("general"), "[2] " + strings.t("visible"), "[3] " + strings.t("displays")]
          StateButton {
            required property string modelData
            required property int index
            width: (tabBar.width - Style.space(12)) / 3
            text: modelData
            selected: root.page === index
            onClicked: { root.page = index; root.confirmReset = false; resetConfirmTimer.stop() }
          }
        }
      }
      PlainLabel { id: errorLabel; visible: root.telemetry && root.telemetry.settingsError; width: parent.width; wrapMode: Text.WordWrap; text: strings.t("saveError"); color: Commons.Color.urgent }
      Item {
        width: parent.width
        readonly property real chromeHeight: headerBar.height + tabBar.height + (errorLabel.visible ? errorLabel.height + Style.space(10) : 0) + Style.space(24)
        readonly property real maxScrollHeight: Math.min(Style.space(520), Math.max(Style.space(180), panel.availableCardHeight > 0 ? panel.availableCardHeight - panel.verticalContentInset - chromeHeight : Style.space(520)))
        height: Math.min(maxScrollHeight, pages.implicitHeight)
        QQC.ScrollView {
          anchors.fill: parent
          contentWidth: availableWidth
          clip: true
          Column {
            id: pages
            width: parent.width
            Column {
              visible: root.page === 0
              width: parent.width
              spacing: Style.space(10)
              Heading { text: strings.t("barPlacement") }
              Row {
                id: posRow
                width: parent.width
                spacing: Style.space(6)
                readonly property string currentPos: (root.barRoot && root.barRoot.position) ? String(root.barRoot.position) : (root.bar && root.bar.position ? String(root.bar.position) : "top")
                Repeater {
                  model: [
                    { value: "top", label: strings.t("pos.top") },
                    { value: "bottom", label: strings.t("pos.bottom") },
                    { value: "left", label: strings.t("pos.left") },
                    { value: "right", label: strings.t("pos.right") }
                  ]
                  StateButton {
                    required property var modelData
                    width: (posRow.width - Style.space(18)) / 4
                    text: modelData.label
                    selected: posRow.currentPos === modelData.value
                    onClicked: if (root.telemetry) root.telemetry.setBarPosition(root.barRoot || root.bar, modelData.value)
                  }
                }
              }
              Heading { text: strings.t("barLook") }
              Row {
                id: lookRow
                width: parent.width
                spacing: Style.space(6)
                readonly property string currentLook: {
                  var hostBar = root.barRoot || root.bar
                  return hostBar && hostBar.barConfig && hostBar.barConfig.background ? String(hostBar.barConfig.background) : "opaque"
                }
                Repeater {
                  model: [
                    { value: "opaque", label: strings.t("look.opaque") },
                    { value: "glassy", label: strings.t("look.glassy") },
                    { value: "none", label: strings.t("look.none") }
                  ]
                  StateButton {
                    required property var modelData
                    width: (lookRow.width - Style.space(12)) / 3
                    text: modelData.label
                    selected: lookRow.currentLook === modelData.value
                    onClicked: if (root.telemetry) root.telemetry.setBarBackground(root.barRoot || root.bar, modelData.value)
                  }
                }
              }
              Grid {
                id: generalGrid
                width: parent.width
                columns: 2
                spacing: Style.space(8)
                Repeater {
                  model: [{key:"overflowAlways",label:strings.t("overflowAlways")},{key:"gameMode",label:strings.t("gaming")},{key:"sleepAware",label:strings.t("sleep")},{key:"visualizer",label:strings.t("visualizer")}]
                  Toggle {
                    id: preferenceToggle
                    required property var modelData
                    property bool helpHovered: false
                    width: (generalGrid.width - Style.space(8)) / 2
                    foreground: Commons.Color.popups.text
                    label: modelData.label
                    checked: root.telemetry ? root.telemetry.settings[modelData.key] : false
                    onClicked: root.toggle(modelData.key)
                    onHovered: function(value) { helpHovered = value }
                    PanelToolTip {
                      visible: root.opened && (preferenceToggle.helpHovered || preferenceToggle.activeFocus)
                      text: strings.t("help." + preferenceToggle.modelData.key)
                      width: Math.min(Style.space(300), implicitWidth)
                    }
                  }
                }
              }
              Rectangle {
                visible: root.telemetry && root.telemetry.hardwarePaused
                width: parent.width
                implicitHeight: gmLabel.implicitHeight + Style.space(12)
                radius: 0
                border.width: 1
                border.color: Commons.Color.accent
                color: Qt.alpha(Commons.Color.accent, 0.12)
                PlainLabel {
                  id: gmLabel
                  anchors.fill: parent
                  anchors.margins: Style.space(6)
                  wrapMode: Text.WordWrap
                  font.pixelSize: Style.font.caption
                  color: Commons.Color.popups.text
                  text: {
                    if (!root.telemetry) return ""
                    var gm = root.telemetry.gameModeInfo || ({})
                    var parts = [strings.t("gm.sensors")]
                    if (gm.powerProfile === "performance") parts.push(strings.t("gm.power"))
                    if (gm.hyprApplied) parts.push(strings.t("gm.compositor"))
                    if (gm.eppCount > 0) parts.push(strings.t("gm.epp"))
                    if (root.telemetry.state && root.telemetry.state.awake) parts.push(strings.t("gm.awake"))
                    if (root.telemetry.state && root.telemetry.state.dnd) parts.push(strings.t("gm.dnd"))
                    return strings.t("gameModeBanner").arg(parts.join(" \u00b7 "))
                  }
                }
              }
              Rectangle {
                width: parent.width
                implicitHeight: diagLabel.implicitHeight + Style.space(12)
                radius: 0
                border.width: 1
                border.color: Qt.alpha(Commons.Color.popups.text, 0.14)
                color: Qt.alpha(Commons.Color.popups.text, 0.03)
                PlainLabel {
                  id: diagLabel
                  anchors.fill: parent
                  anchors.margins: Style.space(6)
                  wrapMode: Text.WordWrap
                  font.pixelSize: Style.font.caption
                  opacity: 0.78
                  text: {
                    if (!root.telemetry) return ""
                    var gpuLabel = root.telemetry.gpuVendor ? (root.telemetry.gpuVendor + " (" + root.telemetry.gpuStatus + ")") : strings.t("noGpu")
                    var sysMon = root.telemetry.monitorProgram(false) || strings.t("unavailable")
                    var gpuMon = root.telemetry.monitorProgram(true) || strings.t("unavailable")
                    var viz = root.telemetry.capabilities && root.telemetry.capabilities.cava ? "cava" : strings.t("unavailable")
                    return strings.t("diagnostics").arg(gpuLabel).arg(sysMon).arg(gpuMon) + " · " + strings.t("visualizer") + ": " + viz
                  }
                }
              }
              Heading { text: strings.t("polling") }
              Row {
                width: parent.width
                spacing: Style.space(8)
                readonly property real cellWidth: (width - Style.space(16)) / 3
                NumberField { foreground: Commons.Color.popups.text; fieldWidth: parent.cellWidth; label: strings.t("cpuInterval"); from:1; to:30; value:root.telemetry?root.telemetry.settings.fastInterval:2; onModified:function(value){root.number("fastInterval",value)} }
                NumberField { foreground: Commons.Color.popups.text; fieldWidth: parent.cellWidth; label: strings.t("gpuInterval"); from:2; to:120; value:root.telemetry?root.telemetry.settings.gpuInterval:5; onModified:function(value){root.number("gpuInterval",value)} }
                NumberField { foreground: Commons.Color.popups.text; fieldWidth: parent.cellWidth; label: strings.t("musicWidth"); from:120; to:480; stepSize:20; value:root.telemetry?root.telemetry.settings.musicWidth:240; onModified:function(value){root.number("musicWidth",value)} }
              }
              Heading { text: strings.t("warnings") }
              Row {
                width: parent.width
                spacing: Style.space(8)
                readonly property real cellWidth: (width - Style.space(16)) / 3
                NumberField { foreground: Commons.Color.popups.text; fieldWidth: parent.cellWidth; label: strings.t("cpuWarn"); from:1; to:100; value:root.telemetry?root.telemetry.settings.cpuWarn:90; onModified:function(value){root.number("cpuWarn",value)} }
                NumberField { foreground: Commons.Color.popups.text; fieldWidth: parent.cellWidth; label: strings.t("ramWarn"); from:1; to:100; value:root.telemetry?root.telemetry.settings.ramWarn:90; onModified:function(value){root.number("ramWarn",value)} }
                NumberField { foreground: Commons.Color.popups.text; fieldWidth: parent.cellWidth; label: strings.t("gpuWarn"); from:1; to:100; value:root.telemetry?root.telemetry.settings.gpuWarn:95; onModified:function(value){root.number("gpuWarn",value)} }
              }
              Row {
                width: parent.width
                spacing: Style.space(8)
                readonly property real cellWidth: (width - Style.space(8)) / 2
                NumberField { foreground: Commons.Color.popups.text; fieldWidth: parent.cellWidth; label: strings.t("tempWarm"); from:30; to:root.telemetry?Math.max(30, root.telemetry.settings.tempHot):110; value:root.telemetry?root.telemetry.settings.tempWarm:75; onModified:function(value){root.number("tempWarm",value)} }
                NumberField { foreground: Commons.Color.popups.text; fieldWidth: parent.cellWidth; label: strings.t("tempHot"); from:root.telemetry?Math.min(120, root.telemetry.settings.tempWarm):40; to:120; value:root.telemetry?root.telemetry.settings.tempHot:85; onModified:function(value){root.number("tempHot",value)} }
              }
              Row {
                id: actionsRow
                width: parent.width
                spacing: Style.space(8)
                StateButton {
                  width: (actionsRow.width - Style.space(8)) / 2
                  text: root.confirmReset ? strings.t("resetConfirm") : strings.t("reset")
                  tooltipText: strings.t("resetHelp")
                  foreground: root.confirmReset ? Commons.Color.urgent : Commons.Color.popups.text
                  selected: root.confirmReset
                  onClicked: {
                    if (root.confirmReset) {
                      root.telemetry.resetAppearance()
                      root.confirmReset = false
                      resetConfirmTimer.stop()
                    } else {
                      root.confirmReset = true
                      resetConfirmTimer.restart()
                    }
                  }
                }
                StateButton {
                  width: (actionsRow.width - Style.space(8)) / 2
                  iconText: "󰑐"
                  text: strings.t("refresh")
                  onClicked: if (root.telemetry) root.telemetry.refreshHardware()
                }
              }
            }
            Column {
              visible: root.page === 1
              width: parent.width
              spacing: Style.space(10)
              Heading { text: strings.t("visibleHelp") }
              Grid {
                id: widgetGrid
                width: parent.width
                columns: 2
                spacing: Style.space(6)
                Repeater {
                  model: [{key:"showCpu",label:"CPU"},{key:"showRam",label:"RAM"},{key:"showGpu",label:"GPU"},{key:"showVolume",label:"VOL"},{key:"showTemperature",label:"TEMP"},{key:"showMusic",label:strings.t("music")},{key:"showIndicators",label:strings.t("indicators")},{key:"showConnections",label:strings.t("connections")},{key:"showPlugins",label:strings.t("plugins")},{key:"showTray",label:strings.t("tray")}]
                  StateButton {
                    required property var modelData
                    width: (widgetGrid.width - Style.space(6)) / 2
                    text: modelData.label
                    selected: root.telemetry ? root.telemetry.settings[modelData.key] : true
                    tooltipText: strings.t("help." + modelData.key)
                    onClicked: root.toggle(modelData.key)
                  }
                }
              }
              Heading { visible: root.pluginEntries.length > 0; text: strings.t("plugins") }
              Grid {
                id: pluginsGrid
                visible: root.pluginEntries.length > 0
                width: parent.width
                columns: root.pluginEntries.length > 1 ? 2 : 1
                spacing: Style.space(6)
                Repeater {
                  model: root.pluginEntries
                  StateButton {
                    required property var modelData
                    width: pluginsGrid.columns > 1 ? (pluginsGrid.width - Style.space(6)) / 2 : pluginsGrid.width
                    text: root.pluginLabel(modelData.id)
                    selected: root.telemetry && root.telemetry.pluginVisible(modelData.id)
                    onClicked: root.telemetry.togglePlugin(modelData.id)
                  }
                }
              }
            }
            Column {
              visible: root.page === 2
              width: parent.width
              spacing: Style.space(10)
              Heading { text: strings.t("displayDefault") }
              Row {
                id: defaultModeRow
                width: parent.width
                spacing: Style.space(6)
                Repeater {
                  model: [{value:"full",label:strings.t("full")},{value:"minimal",label:strings.t("minimal")},{value:"hidden",label:strings.t("hidden")}]
                  StateButton {
                    required property var modelData
                    width: (defaultModeRow.width - Style.space(12)) / 3
                    text: modelData.label
                    selected: root.telemetry && (root.telemetry.settings.monitorDefault || "full") === modelData.value
                    tooltipText: strings.t("help.mode." + modelData.value)
                    onClicked: root.telemetry.save({monitorDefault: modelData.value})
                  }
                }
              }
              Repeater {
                model: Quickshell.screens
                Rectangle {
                  id: screenCard
                  required property var modelData
                  readonly property string screenName: modelData.name
                  readonly property string mode: root.telemetry ? root.telemetry.modeFor(screenName) : "full"
                  readonly property bool isCompact: root.telemetry ? root.telemetry.compactFor(screenName) : false
                  width: parent.width
                  implicitHeight: screenCol.implicitHeight + Style.space(14)
                  radius: 0
                  border.width: 1
                  border.color: Qt.alpha(Commons.Color.popups.text, 0.14)
                  color: Qt.alpha(Commons.Color.popups.text, 0.03)
                  Column {
                    id: screenCol
                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.top: parent.top
                    anchors.margins: Style.space(7)
                    spacing: Style.space(6)
                    Row {
                      width: parent.width
                      spacing: Style.space(6)
                      Heading {
                        width: parent.width - screenMeta.implicitWidth - (compactTag.visible ? compactTag.width + Style.space(12) : Style.space(6))
                        anchors.verticalCenter: parent.verticalCenter
                        text: screenCard.screenName
                      }
                      PlainLabel {
                        id: screenMeta
                        anchors.verticalCenter: parent.verticalCenter
                        text: screenCard.modelData.width + "×" + screenCard.modelData.height
                        font.pixelSize: Style.font.caption
                        opacity: 0.65
                      }
                      Rectangle {
                        id: compactTag
                        visible: screenCard.mode === "full"
                        width: visible ? compactLabel.implicitWidth + Style.space(8) : 0
                        height: Style.space(16)
                        anchors.verticalCenter: parent.verticalCenter
                        radius: 0
                        border.width: 1
                        border.color: Qt.alpha(Commons.Color.accent, 0.45)
                        color: Qt.alpha(Commons.Color.accent, 0.12)
                        PlainLabel {
                          id: compactLabel
                          anchors.centerIn: parent
                          text: screenCard.isCompact ? strings.t("compact") : strings.t("expanded")
                          font.pixelSize: Math.max(8, Style.font.caption - 1)
                          color: Commons.Color.accent
                        }
                      }
                    }
                    Row {
                      id: screenModeRow
                      width: parent.width
                      spacing: Style.space(6)
                      Repeater {
                        model: [{value:"full",label:strings.t("full")},{value:"minimal",label:strings.t("minimal")},{value:"hidden",label:strings.t("hidden")}]
                        StateButton {
                          required property var modelData
                          width: (screenModeRow.width - Style.space(12)) / 3
                          text: modelData.label
                          selected: screenCard.mode === modelData.value
                          tooltipText: strings.t("help.mode." + modelData.value)
                          onClicked: root.telemetry.setMonitor(screenCard.screenName, modelData.value)
                        }
                      }
                    }
                  }
                }
              }
              PlainLabel { width: parent.width; wrapMode: Text.WordWrap; text: strings.t("displayHelp"); color: Commons.Color.popups.text; opacity: 0.65; font.pixelSize: Style.font.caption }
            }
          }
        }
      }
    }
    }
  }
}
