import QtQuick
import QtQuick.Controls as QQC
import qs.Commons
import qs.Commons as Commons
import qs.Ui

// Unified DWM-styled hardware & process breakdown panel for CPU, RAM, GPU, and TEMP.
Item {
  id: root

  required property Item anchorItem
  required property QtObject bar
  property QtObject telemetry: null
  property bool opened: false
  property string section: "cpu"
  property bool frozen: false
  property var snapshot: null
  property string expandedKey: ""
  property var armedKillTarget: null
  signal sectionSelected(string nextSection)
  signal closeRequested()

  Commons.Translations { id: strings; directory: Qt.resolvedUrl("../widgets/status/i18n") }

  Timer {
    id: killResetTimer
    interval: 3500
    onTriggered: root.armedKillTarget = null
  }

  function currentSnapshot() {
    return {
      cpu: telemetry ? telemetry.hardware.cpu : -1,
      ram: telemetry ? telemetry.hardware.ram : -1,
      gpu: telemetry ? telemetry.gpu.gpu : -1,
      gpuTemp: telemetry ? telemetry.gpu.temperature : -1,
      cpuData: telemetry ? telemetry.detailsCpu : ({}),
      gpuData: telemetry ? telemetry.detailsGpu : ({}),
      cpuHistory: telemetry ? telemetry.cpuHistory.slice() : [],
      ramHistory: telemetry ? telemetry.ramHistory.slice() : [],
      gpuHistory: telemetry ? telemetry.gpuHistory.slice() : []
    }
  }

  function toggleFreeze() {
    if (frozen) {
      frozen = false
      snapshot = null
    } else {
      snapshot = currentSnapshot()
      frozen = true
    }
  }

  function stepSection(delta) {
    var order = ["cpu", "ram", "gpu"]
    var idx = order.indexOf(section)
    if (idx < 0) idx = 0
    sectionSelected(order[(idx + delta + order.length) % order.length])
  }

  onFrozenChanged: if (telemetry) telemetry.statsFrozen = frozen
  Component.onDestruction: if (telemetry) telemetry.statsFrozen = false

  onOpenedChanged: {
    if (!opened) {
      frozen = false
      snapshot = null
      expandedKey = ""
      armedKillTarget = null
      killResetTimer.stop()
    }
  }

  readonly property var themePalette: telemetry ? telemetry.themePalette : ({
    green: Commons.Color.accent,
    blue: Commons.Color.accent,
    magenta: Commons.Color.accent,
    cyan: Commons.Color.accent,
    yellow: Commons.Color.accent,
    red: Commons.Color.urgent,
    muted: Commons.Color.popups.text
  })
  readonly property var prefs: telemetry ? telemetry.settings : ({ cpuWarn: 90, ramWarn: 90, gpuWarn: 95, tempWarm: 75, tempHot: 85 })
  readonly property var activeCpuData: frozen && snapshot ? snapshot.cpuData : (telemetry ? telemetry.detailsCpu : ({}))
  readonly property var activeGpuData: frozen && snapshot ? snapshot.gpuData : (telemetry ? telemetry.detailsGpu : ({}))
  readonly property var cpuData: activeCpuData || ({ cores: [], coreCount: 0, freqAvgMhz: -1, freqMaxMhz: -1, cpuTemp: -1, load: [], netRxBps: -1, netTxBps: -1, diskUsedGb: -1, diskTotalGb: -1, memTotalKb: 0, memUsedKb: 0, memAvailableKb: 0, memAppsKb: 0, memCachedKb: 0, swapTotalKb: 0, swapUsedKb: 0, topCpu: [], topRam: [] })
  readonly property var gpuData: activeGpuData || ({ available: false, status: "loading", vendor: "", device: "", name: "", gpu: -1, temperature: -1, vramUsedMb: -1, vramTotalMb: -1, powerW: -1, powerLimitW: -1, clockMhz: -1, processes: [] })
  readonly property var cpuHist: frozen && snapshot ? snapshot.cpuHistory : (telemetry ? telemetry.cpuHistory : [])
  readonly property var ramHist: frozen && snapshot ? snapshot.ramHistory : (telemetry ? telemetry.ramHistory : [])
  readonly property var gpuHist: frozen && snapshot ? snapshot.gpuHistory : (telemetry ? telemetry.gpuHistory : [])

  readonly property int liveCpu: cpuData && cpuData.cpu >= 0 ? cpuData.cpu : (frozen && snapshot ? snapshot.cpu : (telemetry ? telemetry.hardware.cpu : -1))
  readonly property int liveRam: cpuData && cpuData.ram >= 0 ? cpuData.ram : (frozen && snapshot ? snapshot.ram : (telemetry ? telemetry.hardware.ram : -1))
  readonly property int liveGpu: gpuData && gpuData.gpu >= 0 ? gpuData.gpu : (frozen && snapshot ? snapshot.gpu : (telemetry ? telemetry.gpu.gpu : -1))
  readonly property int liveGpuTemp: gpuData && gpuData.temperature >= 0 ? gpuData.temperature : (frozen && snapshot ? snapshot.gpuTemp : (telemetry ? telemetry.gpu.temperature : -1))
  readonly property string fastStatus: telemetry ? telemetry.hardwareStatus : "loading"
  readonly property string gpuStatus: telemetry ? telemetry.gpuStatus : "loading"

  function formatKb(kb) {
    if (typeof kb !== "number" || kb < 0) return "—"
    if (kb >= 1048576) return (kb / 1048576).toFixed(1) + " GiB"
    return Math.round(kb / 1024) + " MiB"
  }

  function formatMb(mb) {
    if (typeof mb !== "number" || mb < 0) return "—"
    if (mb >= 1024) return (mb / 1024).toFixed(1) + " GiB"
    return Math.round(mb) + " MiB"
  }

  function formatGhz(mhz) {
    if (typeof mhz !== "number" || mhz <= 0) return "—"
    return (mhz / 1000).toFixed(2) + " GHz"
  }

  function formatRate(bps) {
    if (typeof bps !== "number" || bps < 0) return "—"
    if (bps >= 1048576) return (bps / 1048576).toFixed(1) + " MB/s"
    if (bps >= 1024) return Math.round(bps / 1024) + " KB/s"
    return Math.round(bps) + " B/s"
  }

  function peakOf(list) {
    if (!Array.isArray(list) || list.length === 0) return -1
    var best = -1
    for (var i = 0; i < list.length; i++) if (list[i] > best) best = list[i]
    return best
  }

  function barColor(value, warn, fallback) {
    if (value < 0) return themePalette.muted
    if (value >= warn) return themePalette.red
    if (value >= Math.round(warn * 0.8)) return themePalette.yellow
    return fallback
  }

  function tempColor(temp) {
    if (temp < 0) return themePalette.muted
    if (temp >= (prefs.tempHot || 85)) return themePalette.red
    if (temp >= (prefs.tempWarm || 75)) return themePalette.yellow
    return themePalette.cyan
  }

  function gpuSummaryLabel() {
    if (gpuStatus === "sleep") return "SLP"
    if (gpuStatus === "paused" && liveGpu < 0) return "PAU"
    if (gpuStatus === "missing" || gpuStatus === "unknown") return "N/A"
    if (gpuStatus === "error") return "ERR"
    return liveGpu >= 0 ? liveGpu + "%" : "—"
  }

  function isArmedKill(entry, fallbackName) {
    if (!armedKillTarget || !entry) return false
    var pname = String(entry.name || fallbackName || "")
    return armedKillTarget.pid === Number(entry.pid)
      && armedKillTarget.startTime === String(entry.startTime || "")
      && armedKillTarget.name === pname
  }

  function requestKillPid(pid, startTime, procName) {
    var num = Number(pid)
    var st = String(startTime || "")
    var pname = String(procName || "")
    if (!Number.isInteger(num) || num <= 1 || !st || !pname) return
    if (armedKillTarget && armedKillTarget.pid === num && armedKillTarget.startTime === st && armedKillTarget.name === pname) {
      armedKillTarget = null
      killResetTimer.stop()
      if (telemetry) telemetry.terminatePid(num, st, pname)
    } else {
      armedKillTarget = { pid: num, startTime: st, name: pname }
      killResetTimer.restart()
    }
  }

  function closeForPopoutSwitch() { root.closeRequested() }

  QtObject {
    id: panelOwner
    function close() { root.closeRequested() }
    function closeForPopoutSwitch() { root.closeRequested() }
  }

  component SparkBars: Item {
    property var samples: []
    property color fillColor: Commons.Color.accent
    implicitHeight: Style.space(20)
    Row {
      anchors.fill: parent
      spacing: Style.space(2)
      Repeater {
        model: 24
        Rectangle {
          required property int index
          readonly property int count: parent.parent.samples ? parent.parent.samples.length : 0
          readonly property int offset: count - 24
          readonly property int val: index + offset >= 0 && index + offset < count ? parent.parent.samples[index + offset] : -1
          width: Math.max(Style.space(2), (parent.width - Style.space(2) * 23) / 24)
          height: val < 0 ? Style.space(2) : Math.max(Style.space(3), Math.round((val / 100) * parent.height))
          anchors.bottom: parent.bottom
          radius: 0
          color: parent.parent.fillColor
          opacity: val < 0 ? 0.16 : 0.85
          Behavior on height { NumberAnimation { duration: Style.duration(140); easing.type: Easing.OutCubic } }
        }
      }
    }
  }

  // Crisp DWM tile with 1px rules and active top/bottom edge indicator.
  component SummaryCard: Rectangle {
    id: card
    property string title: ""
    property string primaryValue: "—"
    property string badgeValue: ""
    property color badgeColor: Commons.Color.popups.text
    property string subtitle: ""
    property string peakHint: ""
    property color accentColor: Commons.Color.accent
    property var history: []
    property bool active: false
    signal clicked()

    radius: 0
    color: active ? Qt.alpha(accentColor, 0.12) : Qt.alpha(Commons.Color.popups.text, 0.04)
    border.width: 1
    border.color: active ? accentColor : Qt.alpha(Commons.Color.popups.text, 0.16)
    implicitHeight: cardBody.implicitHeight + Style.space(14)

    Rectangle {
      visible: card.active
      anchors.left: parent.left
      anchors.right: parent.right
      anchors.top: parent.top
      height: Style.space(2)
      color: card.accentColor
    }

    MouseArea {
      id: cardHover
      anchors.fill: parent
      hoverEnabled: true
      cursorShape: Qt.PointingHandCursor
      onClicked: card.clicked()
    }

    PanelToolTip {
      visible: root.opened && cardHover.containsMouse && card.peakHint !== ""
      text: card.peakHint
    }

    Column {
      id: cardBody
      anchors.fill: parent
      anchors.margins: Style.space(7)
      spacing: Style.space(4)
      Row {
        width: parent.width
        PlainLabel {
          width: parent.width - badgeText.implicitWidth
          text: "[" + card.title + "]"
          font.pixelSize: Style.font.caption
          font.bold: true
          opacity: 0.78
          elide: Text.ElideRight
        }
        PlainLabel {
          id: badgeText
          visible: card.badgeValue !== ""
          text: card.badgeValue
          font.pixelSize: Style.font.caption
          font.bold: true
          color: card.badgeColor
        }
      }
      PlainLabel {
        width: parent.width
        text: card.primaryValue
        font.pixelSize: Style.font.title
        font.bold: true
        color: card.accentColor
        elide: Text.ElideRight
      }
      PlainLabel {
        width: parent.width
        text: card.subtitle
        font.pixelSize: Style.font.caption
        opacity: 0.72
        elide: Text.ElideRight
      }
      SparkBars {
        width: parent.width
        samples: card.history
        fillColor: card.accentColor
      }
    }
  }

  component ProcessRow: Item {
    id: pRow
    property string keyId: ""
    property string procName: ""
    property int procCount: 1
    property int leadPid: 0
    property var children: []
    property string primaryStat: ""
    property string secondaryStat: ""
    property real ratio: 0
    property color fillColor: Commons.Color.accent
    property string badge: ""
    readonly property bool canExpand: Array.isArray(children) && children.length > 0
    readonly property bool isExpanded: root.expandedKey !== "" && root.expandedKey === keyId

    width: parent ? parent.width : 0
    implicitHeight: rowCol.implicitHeight + Style.space(4)

    Column {
      id: rowCol
      width: parent.width
      spacing: Style.space(4)

      Item {
        width: parent.width
        implicitHeight: Style.space(28)

        Rectangle {
          anchors.fill: parent
          color: pRow.isExpanded ? Qt.alpha(fillColor, 0.08) : rowMouse.containsMouse && pRow.canExpand ? Qt.alpha(Commons.Color.popups.text, 0.05) : "transparent"
        }

        MouseArea {
          id: rowMouse
          anchors.fill: parent
          hoverEnabled: true
          enabled: pRow.canExpand
          cursorShape: pRow.canExpand ? Qt.PointingHandCursor : Qt.ArrowCursor
          onClicked: root.expandedKey = pRow.isExpanded ? "" : pRow.keyId
        }

        Column {
          anchors.fill: parent
          anchors.leftMargin: Style.space(2)
          anchors.rightMargin: Style.space(2)
          anchors.verticalCenter: parent.verticalCenter
          spacing: Style.space(4)
          Row {
            width: parent.width
            spacing: Style.space(6)
            PlainLabel {
              width: Math.max(Style.space(40), parent.width - statLabel.implicitWidth - countLabel.implicitWidth - typeBadge.implicitWidth - (typeBadge.visible ? Style.space(18) : Style.space(12)))
              anchors.verticalCenter: parent.verticalCenter
              text: (pRow.canExpand ? (pRow.isExpanded ? "▾ " : "▸ ") : "") + procName
              elide: Text.ElideRight
              font.pixelSize: Style.font.body
            }
            Rectangle {
              id: typeBadge
              visible: badge !== ""
              anchors.verticalCenter: parent.verticalCenter
              width: visible ? badgeLabel.implicitWidth + Style.space(8) : 0
              height: Style.space(16)
              radius: 0
              border.width: 1
              border.color: Qt.alpha(fillColor, 0.45)
              color: Qt.alpha(fillColor, 0.14)
              PlainLabel {
                id: badgeLabel
                anchors.centerIn: parent
                text: badge
                font.pixelSize: Math.max(8, Style.font.caption - 1)
                font.bold: true
                color: fillColor
              }
            }
            PlainLabel {
              id: countLabel
              visible: procCount > 1
              anchors.verticalCenter: parent.verticalCenter
              text: "×" + procCount
              font.pixelSize: Style.font.caption
              opacity: 0.65
            }
            PlainLabel {
              id: statLabel
              anchors.verticalCenter: parent.verticalCenter
              text: secondaryStat ? (primaryStat + " · " + secondaryStat) : primaryStat
              font.pixelSize: Style.font.caption
              font.bold: true
              color: Commons.Color.popups.text
            }
          }
          Rectangle {
            width: parent.width
            height: Style.space(3)
            radius: 0
            color: Qt.alpha(Commons.Color.popups.text, 0.12)
            Rectangle {
              width: Math.max(ratio > 0 ? Style.space(3) : 0, Math.min(parent.width, parent.width * ratio))
              height: parent.height
              radius: 0
              color: fillColor
              Behavior on width { NumberAnimation { duration: Style.duration(150); easing.type: Easing.OutCubic } }
            }
          }
        }
      }

      Column {
        visible: pRow.isExpanded
        width: parent.width - Style.space(12)
        anchors.right: parent.right
        spacing: Style.space(4)

        Repeater {
          model: Array.isArray(pRow.children) && pRow.children.length > 0 ? pRow.children : []
          Row {
            required property var modelData
            readonly property bool armed: root.isArmedKill(modelData, pRow.procName)
            width: parent.width
            spacing: Style.space(6)
            PlainLabel {
              width: parent.width - killBtn.width - Style.space(6)
              anchors.verticalCenter: parent.verticalCenter
              text: "PID " + modelData.pid
                + (modelData.cpu !== undefined && modelData.cpu >= 0 ? (" · " + Number(modelData.cpu).toFixed(1) + "%") : "")
                + (modelData.rssKb !== undefined && modelData.rssKb >= 0 ? (" · " + root.formatKb(modelData.rssKb)) : "")
              font.pixelSize: Style.font.caption
              opacity: 0.78
              elide: Text.ElideRight
            }
            StateButton {
              id: killBtn
              visible: modelData.pid > 1 && !!modelData.startTime && !!(modelData.name || pRow.procName)
              height: Style.space(22)
              horizontalPadding: Style.space(8)
              verticalPadding: 0
              selected: parent.armed
              text: parent.armed ? strings.t("panel.confirmEnd") : strings.t("panel.end")
              foreground: parent.armed ? Commons.Color.urgent : Commons.Color.popups.text
              onClicked: root.requestKillPid(modelData.pid, modelData.startTime || "", modelData.name || pRow.procName)
            }
          }
        }
      }
    }
  }

  KeyboardPanel {
    id: panel
    anchorItem: root.anchorItem
    bar: root.bar
    owner: panelOwner
    open: root.opened
    focusTarget: panel.loadedContent
    contentWidth: fittedContentWidth(Style.space(480))
    contentHeight: fittedContentHeight(panel.loadedContentHeight)

    content: Component {
      Column {
        id: column
        width: parent.width
        spacing: Style.space(8)
        Keys.onEscapePressed: root.closeRequested()
        Keys.onLeftPressed: root.stepSection(-1)
        Keys.onRightPressed: root.stepSection(1)
        Keys.onPressed: function(event) {
          if (event.key === Qt.Key_1) { root.sectionSelected("cpu"); event.accepted = true }
          else if (event.key === Qt.Key_2) { root.sectionSelected("ram"); event.accepted = true }
          else if (event.key === Qt.Key_3) { root.sectionSelected("gpu"); event.accepted = true }
          else if (event.key === Qt.Key_F || event.key === Qt.Key_Space) { root.toggleFreeze(); event.accepted = true }
          else if (event.key === Qt.Key_R) { if (root.telemetry) root.telemetry.refreshHardware(); event.accepted = true }
        }

        Row {
          id: headerRow
          width: parent.width
          spacing: Style.space(4)
          Column {
            readonly property real rightUsed: freezeBtn.width + refreshBtn.width + closeBtn.width
              + (btopBtn.visible ? btopBtn.width + Style.space(4) : 0)
              + (nvtopBtn.visible ? nvtopBtn.width + Style.space(4) : 0) + Style.space(12)
            width: Math.max(Style.space(100), parent.width - rightUsed)
            anchors.verticalCenter: parent.verticalCenter
            PlainLabel {
              width: parent.width
              text: strings.t("panel.title")
              font.pixelSize: Style.font.title
              font.bold: true
              elide: Text.ElideRight
            }
            PlainLabel {
              width: parent.width
              text: root.frozen
                ? strings.t("panel.frozen")
                : (root.telemetry && root.telemetry.hardwarePaused
                  ? strings.t("state.paused")
                  : strings.t("panel.subtitle").arg(root.fastStatus === "ok" ? strings.t("panel.live") : root.fastStatus))
              font.pixelSize: Style.font.caption
              color: root.frozen ? themePalette.yellow : Commons.Color.popups.text
              opacity: root.frozen ? 0.95 : 0.68
              elide: Text.ElideRight
            }
          }
          StateButton {
            id: btopBtn
            visible: !!(root.telemetry && root.telemetry.monitorProgram(false))
            height: Style.space(28)
            horizontalPadding: Style.space(8)
            verticalPadding: 0
            text: root.telemetry ? root.telemetry.monitorProgram(false) : ""
            tooltipText: strings.t("panel.openTui")
            onClicked: {
              root.closeRequested()
              if (root.telemetry) root.telemetry.launchMonitor(false)
            }
          }
          StateButton {
            id: nvtopBtn
            visible: !!(root.telemetry && root.telemetry.capabilities && root.telemetry.capabilities.nvtop)
            height: Style.space(28)
            horizontalPadding: Style.space(8)
            verticalPadding: 0
            text: "nvtop"
            tooltipText: strings.t("panel.openGpuTui")
            onClicked: {
              root.closeRequested()
              if (root.telemetry) root.telemetry.launchMonitor(true)
            }
          }
          StateButton {
            id: freezeBtn
            width: Style.space(30)
            height: Style.space(28)
            horizontalPadding: 0
            verticalPadding: 0
            selected: root.frozen
            iconText: root.frozen ? "󰐊" : "󰏤"
            tooltipText: strings.t("panel.freeze")
            onClicked: root.toggleFreeze()
          }
          StateButton {
            id: refreshBtn
            width: Style.space(30)
            height: Style.space(28)
            horizontalPadding: 0
            verticalPadding: 0
            iconText: "󰑐"
            tooltipText: strings.t("panel.refresh")
            onClicked: {
              if (root.frozen) { root.frozen = false; root.snapshot = null }
              if (root.telemetry) root.telemetry.refreshHardware()
            }
          }
          StateButton {
            id: closeBtn
            width: Style.space(30)
            height: Style.space(28)
            horizontalPadding: 0
            verticalPadding: 0
            iconText: "󰅖"
            tooltipText: strings.t("panel.close")
            onClicked: root.closeRequested()
          }
        }

        Row {
          id: cardsRow
          width: parent.width
          spacing: Style.space(6)
          readonly property real cardWidth: (width - Style.space(12)) / 3

          SummaryCard {
            width: parent.cardWidth
            title: "CPU"
            primaryValue: root.liveCpu >= 0 ? root.liveCpu + "%" : "—"
            badgeValue: root.cpuData && root.cpuData.cpuTemp >= 0 ? root.cpuData.cpuTemp + "°C" : ""
            badgeColor: root.tempColor(root.cpuData ? root.cpuData.cpuTemp : -1)
            subtitle: root.cpuData && root.cpuData.freqAvgMhz > 0
              ? root.formatGhz(root.cpuData.freqAvgMhz) + (root.cpuData.coreCount > 0 ? " · " + root.cpuData.coreCount + "T" : "")
              : (root.cpuData && root.cpuData.load && root.cpuData.load.length > 0 ? strings.t("panel.load") + " " + root.cpuData.load[0] : "—")
            peakHint: root.peakOf(root.cpuHist) >= 0 ? strings.t("panel.peak").arg(root.peakOf(root.cpuHist)) : ""
            accentColor: root.barColor(root.liveCpu, root.prefs.cpuWarn || 90, themePalette.green)
            history: root.cpuHist
            active: root.section === "cpu"
            onClicked: root.sectionSelected("cpu")
          }

          SummaryCard {
            width: parent.cardWidth
            title: "RAM"
            primaryValue: root.liveRam >= 0 ? root.liveRam + "%" : "—"
            badgeValue: root.cpuData && root.cpuData.memTotalKb > 0 ? root.formatKb(root.cpuData.memUsedKb) : ""
            badgeColor: Commons.Color.popups.text
            subtitle: root.cpuData && root.cpuData.memTotalKb > 0
              ? root.formatKb(root.cpuData.memTotalKb) + (root.cpuData.swapTotalKb > 0 ? " · S " + root.formatKb(root.cpuData.swapUsedKb) : "")
              : "—"
            peakHint: root.peakOf(root.ramHist) >= 0 ? strings.t("panel.peak").arg(root.peakOf(root.ramHist)) : ""
            accentColor: root.barColor(root.liveRam, root.prefs.ramWarn || 90, themePalette.blue)
            history: root.ramHist
            active: root.section === "ram"
            onClicked: root.sectionSelected("ram")
          }

          SummaryCard {
            width: parent.cardWidth
            title: root.telemetry && root.telemetry.gpuVendor ? root.telemetry.gpuVendor : "GPU"
            primaryValue: root.gpuSummaryLabel()
            badgeValue: root.liveGpuTemp >= 0 ? root.liveGpuTemp + "°C" : ""
            badgeColor: root.tempColor(root.liveGpuTemp)
            subtitle: root.gpuData && root.gpuData.vramTotalMb > 0
              ? root.formatMb(root.gpuData.vramUsedMb) + " / " + root.formatMb(root.gpuData.vramTotalMb)
              : strings.t("state." + root.gpuStatus)
            peakHint: root.peakOf(root.gpuHist) >= 0 ? strings.t("panel.peak").arg(root.peakOf(root.gpuHist)) : ""
            accentColor: root.barColor(root.liveGpu, root.prefs.gpuWarn || 95, themePalette.magenta)
            history: root.gpuHist
            active: root.section === "gpu"
            onClicked: root.sectionSelected("gpu")
          }
        }

        // Compact disk & network strip.
        Rectangle {
          id: ioStrip
          visible: (root.cpuData && root.cpuData.diskTotalGb > 0) || (root.cpuData && root.cpuData.netRxBps >= 0)
          width: parent.width
          height: Style.space(24)
          radius: 0
          border.width: 1
          border.color: Qt.alpha(Commons.Color.popups.text, 0.14)
          color: Qt.alpha(Commons.Color.popups.text, 0.03)
          Row {
            anchors.fill: parent
            anchors.leftMargin: Style.space(8)
            anchors.rightMargin: Style.space(8)
            PlainLabel {
              width: parent.width / 2
              anchors.verticalCenter: parent.verticalCenter
              text: root.cpuData && root.cpuData.diskTotalGb > 0
                ? strings.t("panel.disk") + ": " + Number(root.cpuData.diskUsedGb).toFixed(1) + " / " + Number(root.cpuData.diskTotalGb).toFixed(0) + " GiB"
                : ""
              font.pixelSize: Style.font.caption
              opacity: 0.78
              elide: Text.ElideRight
            }
            PlainLabel {
              width: parent.width / 2
              anchors.verticalCenter: parent.verticalCenter
              horizontalAlignment: Text.AlignRight
              text: root.cpuData && root.cpuData.netRxBps >= 0
                ? strings.t("panel.net") + ": ↓ " + root.formatRate(root.cpuData.netRxBps) + " · ↑ " + root.formatRate(root.cpuData.netTxBps)
                : ""
              font.pixelSize: Style.font.caption
              opacity: 0.78
              elide: Text.ElideRight
            }
          }
        }

        Row {
          id: tabsRow
          width: parent.width
          spacing: Style.space(6)
          Repeater {
            model: [
              { id: "cpu", label: "[1] " + strings.t("panel.tabCpu") },
              { id: "ram", label: "[2] " + strings.t("panel.tabRam") },
              { id: "gpu", label: "[3] " + strings.t("panel.tabGpu") }
            ]
            StateButton {
              required property var modelData
              width: (parent.width - Style.space(12)) / 3
              text: modelData.label
              selected: root.section === modelData.id
              onClicked: root.sectionSelected(modelData.id)
            }
          }
        }

        Item {
          width: parent.width
          readonly property real chromeHeight: headerRow.height + cardsRow.height + (ioStrip.visible ? ioStrip.height : 0) + tabsRow.height + column.spacing * (ioStrip.visible ? 4 : 3)
          readonly property real maxScrollHeight: Math.min(
            Style.space(430),
            Math.max(Style.space(160), panel.availableCardHeight > 0 ? panel.availableCardHeight - panel.verticalContentInset - chromeHeight : Style.space(420))
          )
          height: Math.min(maxScrollHeight, detailsStack.implicitHeight)

          QQC.ScrollView {
            anchors.fill: parent
            contentWidth: availableWidth
            clip: true

            Column {
              id: detailsStack
              width: parent.width
              spacing: Style.space(8)

              Column {
                visible: root.section === "cpu"
                width: parent.width
                spacing: Style.space(8)

                Row {
                  width: parent.width
                  PlainLabel {
                    width: parent.width / 2
                    text: root.cpuData && root.cpuData.freqMaxMhz > 0
                      ? strings.t("panel.cpuClocks").arg(root.formatGhz(root.cpuData.freqAvgMhz)).arg(root.formatGhz(root.cpuData.freqMaxMhz))
                      : strings.t("panel.perCore")
                    font.pixelSize: Style.font.caption
                    opacity: 0.75
                  }
                  PlainLabel {
                    width: parent.width / 2
                    horizontalAlignment: Text.AlignRight
                    text: root.cpuData && root.cpuData.load && root.cpuData.load.length >= 3
                      ? strings.t("panel.load") + ": " + root.cpuData.load.join(" · ")
                      : ""
                    font.pixelSize: Style.font.caption
                    opacity: 0.75
                  }
                }

                Grid {
                  visible: root.cpuData && Array.isArray(root.cpuData.cores) && root.cpuData.cores.length > 0
                  width: parent.width
                  readonly property int totalCores: root.cpuData && Array.isArray(root.cpuData.cores) ? root.cpuData.cores.length : 0
                  columns: totalCores <= 4 ? Math.max(1, totalCores) : (totalCores <= 8 ? 4 : 8)
                  spacing: Style.space(3)
                  Repeater {
                    model: root.cpuData && Array.isArray(root.cpuData.cores) ? root.cpuData.cores : []
                    Rectangle {
                      required property int modelData
                      required property int index
                      readonly property color cellColor: root.barColor(modelData, root.prefs.cpuWarn || 90, themePalette.green)
                      width: (parent.width - Style.space(3) * (parent.columns - 1)) / parent.columns
                      height: Style.space(26)
                      radius: 0
                      border.width: 1
                      border.color: Qt.alpha(Commons.Color.popups.text, 0.1)
                      color: Qt.alpha(Commons.Color.popups.text, 0.03)
                      Rectangle {
                        anchors.left: parent.left
                        anchors.right: parent.right
                        anchors.bottom: parent.bottom
                        height: Math.max(Style.space(2), Math.round((Math.min(100, Math.max(0, modelData)) / 100) * parent.height))
                        radius: 0
                        color: cellColor
                        opacity: 0.25
                        Behavior on height { NumberAnimation { duration: Style.duration(140); easing.type: Easing.OutCubic } }
                      }
                      Column {
                        anchors.centerIn: parent
                        spacing: 0
                        PlainLabel {
                          anchors.horizontalCenter: parent.horizontalCenter
                          text: "C" + index
                          font.pixelSize: Math.max(8, Style.font.caption - 2)
                          opacity: 0.62
                        }
                        PlainLabel {
                          anchors.horizontalCenter: parent.horizontalCenter
                          text: modelData + "%"
                          font.pixelSize: Math.max(9, Style.font.caption - 1)
                          font.bold: true
                          color: cellColor
                        }
                      }
                    }
                  }
                }

                PanelSeparator { foreground: Commons.Color.popups.text }

                Row {
                  width: parent.width
                  PlainLabel {
                    width: parent.width / 2
                    text: strings.t("panel.whereCpu")
                    font.pixelSize: Style.font.caption
                    font.bold: true
                    color: Commons.Color.accent
                  }
                  PlainLabel {
                    width: parent.width / 2
                    horizontalAlignment: Text.AlignRight
                    text: strings.t("panel.pids")
                    font.pixelSize: Style.font.caption
                    opacity: 0.55
                  }
                }

                Repeater {
                  model: root.cpuData && Array.isArray(root.cpuData.topCpu) ? root.cpuData.topCpu : []
                  ProcessRow {
                    required property var modelData
                    keyId: "cpu:" + modelData.name
                    procName: modelData.name
                    procCount: modelData.count || 1
                    leadPid: modelData.pid || 0
                    children: modelData.children || []
                    primaryStat: Number(modelData.cpu || 0).toFixed(1) + "%"
                    secondaryStat: root.formatKb(modelData.rssKb || 0)
                    ratio: Math.min(1, Number(modelData.cpu || 0) / Math.max(10, root.liveCpu > 0 ? root.liveCpu : 100))
                    fillColor: root.barColor(modelData.cpu, root.prefs.cpuWarn || 90, themePalette.green)
                  }
                }

                PlainLabel {
                  visible: !root.cpuData || !Array.isArray(root.cpuData.topCpu) || root.cpuData.topCpu.length === 0
                  width: parent.width
                  text: strings.t("state.loading")
                  font.pixelSize: Style.font.caption
                  opacity: 0.65
                }
              }

              Column {
                visible: root.section === "ram"
                width: parent.width
                spacing: Style.space(8)

                Column {
                  visible: root.cpuData && root.cpuData.memTotalKb > 0
                  width: parent.width
                  spacing: Style.space(6)
                  readonly property real totalKb: Math.max(1, root.cpuData ? root.cpuData.memTotalKb : 1)
                  readonly property real appsFrac: Math.min(1, (root.cpuData ? root.cpuData.memAppsKb : 0) / totalKb)
                  readonly property real cacheFrac: Math.min(1 - appsFrac, Math.max(0, (root.cpuData ? root.cpuData.memUsedKb - root.cpuData.memAppsKb : 0)) / totalKb)

                  PlainLabel {
                    width: parent.width
                    text: strings.t("panel.memSplit")
                    font.pixelSize: Style.font.caption
                    font.bold: true
                    color: Commons.Color.accent
                  }

                  Rectangle {
                    width: parent.width
                    height: Style.space(8)
                    radius: 0
                    border.width: 1
                    border.color: Qt.alpha(Commons.Color.popups.text, 0.16)
                    color: Qt.alpha(Commons.Color.popups.text, 0.06)
                    Row {
                      anchors.fill: parent
                      Rectangle {
                        width: Math.round(parent.width * parent.parent.parent.appsFrac)
                        height: parent.height
                        color: themePalette.blue
                        Behavior on width { NumberAnimation { duration: Style.duration(150); easing.type: Easing.OutCubic } }
                      }
                      Rectangle {
                        width: Math.round(parent.width * parent.parent.parent.cacheFrac)
                        height: parent.height
                        color: themePalette.cyan
                        opacity: 0.75
                        Behavior on width { NumberAnimation { duration: Style.duration(150); easing.type: Easing.OutCubic } }
                      }
                    }
                  }

                  Row {
                    width: parent.width
                    spacing: Style.space(12)
                    PlainLabel {
                      text: strings.t("panel.memApps") + ": " + root.formatKb(root.cpuData ? root.cpuData.memAppsKb : -1)
                      font.pixelSize: Style.font.caption
                      color: themePalette.blue
                    }
                    PlainLabel {
                      text: strings.t("panel.memCache") + ": " + root.formatKb(root.cpuData ? root.cpuData.memCachedKb : -1)
                      font.pixelSize: Style.font.caption
                      color: themePalette.cyan
                    }
                    PlainLabel {
                      text: strings.t("panel.memFree") + ": " + root.formatKb(root.cpuData ? root.cpuData.memAvailableKb : -1)
                      font.pixelSize: Style.font.caption
                      opacity: 0.75
                    }
                  }

                  PlainLabel {
                    visible: root.cpuData && root.cpuData.swapTotalKb > 0
                    text: strings.t("panel.swap") + ": " + root.formatKb(root.cpuData ? root.cpuData.swapUsedKb : 0) + " / " + root.formatKb(root.cpuData ? root.cpuData.swapTotalKb : 0)
                    font.pixelSize: Style.font.caption
                    opacity: 0.75
                  }
                }

                PanelSeparator { foreground: Commons.Color.popups.text }

                Row {
                  width: parent.width
                  PlainLabel {
                    width: parent.width / 2
                    text: strings.t("panel.whereRam")
                    font.pixelSize: Style.font.caption
                    font.bold: true
                    color: Commons.Color.accent
                  }
                  PlainLabel {
                    width: parent.width / 2
                    horizontalAlignment: Text.AlignRight
                    text: strings.t("panel.pids")
                    font.pixelSize: Style.font.caption
                    opacity: 0.55
                  }
                }

                Repeater {
                  model: root.cpuData && Array.isArray(root.cpuData.topRam) ? root.cpuData.topRam : []
                  ProcessRow {
                    required property var modelData
                    keyId: "ram:" + modelData.name
                    procName: modelData.name
                    procCount: modelData.count || 1
                    leadPid: modelData.pid || 0
                    children: modelData.children || []
                    primaryStat: root.formatKb(modelData.rssKb || 0)
                    secondaryStat: Number(modelData.memPct || 0).toFixed(1) + "%"
                    ratio: Math.min(1, Number(modelData.rssKb || 0) / Math.max(1, root.cpuData && root.cpuData.memUsedKb > 0 ? root.cpuData.memUsedKb : 1))
                    fillColor: themePalette.blue
                  }
                }
              }

              Column {
                visible: root.section === "gpu"
                width: parent.width
                spacing: Style.space(8)

                Row {
                  width: parent.width
                  spacing: Style.space(8)
                  PlainLabel {
                    width: Math.max(Style.space(80), parent.width - (sampleGpuBtn.visible ? sampleGpuBtn.width + Style.space(8) : 0))
                    anchors.verticalCenter: parent.verticalCenter
                    text: root.gpuData && root.gpuData.name
                      ? root.gpuData.name + (root.gpuData.device ? " · " + root.gpuData.device : "")
                      : ((root.telemetry && root.telemetry.gpuVendor ? root.telemetry.gpuVendor : "GPU") + (root.telemetry && root.telemetry.gpuDevice ? " · " + root.telemetry.gpuDevice : ""))
                    font.pixelSize: Style.font.caption
                    font.bold: true
                    opacity: 0.85
                    elide: Text.ElideRight
                  }
                  StateButton {
                    id: sampleGpuBtn
                    visible: root.gpuStatus === "sleep" || root.gpuStatus === "paused"
                    height: Style.space(24)
                    horizontalPadding: Style.space(8)
                    verticalPadding: 0
                    text: strings.t("panel.sampleOnce")
                    onClicked: if (root.telemetry) root.telemetry.refreshHardware()
                  }
                }

                Column {
                  visible: root.gpuData && root.gpuData.vramTotalMb > 0
                  width: parent.width
                  spacing: Style.space(4)
                  Row {
                    width: parent.width
                    PlainLabel {
                      width: parent.width / 2
                      text: "VRAM " + root.formatMb(root.gpuData.vramUsedMb) + " / " + root.formatMb(root.gpuData.vramTotalMb)
                      font.pixelSize: Style.font.caption
                    }
                    PlainLabel {
                      width: parent.width / 2
                      horizontalAlignment: Text.AlignRight
                      text: root.gpuData.vramTotalMb > 0 && root.gpuData.vramUsedMb >= 0
                        ? Math.round(100 * root.gpuData.vramUsedMb / root.gpuData.vramTotalMb) + "%"
                        : ""
                      font.pixelSize: Style.font.caption
                      font.bold: true
                      color: themePalette.magenta
                    }
                  }
                  Rectangle {
                    width: parent.width
                    height: Style.space(8)
                    radius: 0
                    border.width: 1
                    border.color: Qt.alpha(Commons.Color.popups.text, 0.16)
                    color: Qt.alpha(Commons.Color.popups.text, 0.06)
                    Rectangle {
                      width: root.gpuData.vramTotalMb > 0 && root.gpuData.vramUsedMb >= 0
                        ? Math.round(parent.width * Math.min(1, root.gpuData.vramUsedMb / root.gpuData.vramTotalMb))
                        : 0
                      height: parent.height
                      radius: 0
                      color: themePalette.magenta
                      Behavior on width { NumberAnimation { duration: Style.duration(150); easing.type: Easing.OutCubic } }
                    }
                  }
                }

                Row {
                  visible: root.gpuData && (root.gpuData.powerW >= 0 || root.gpuData.clockMhz >= 0 || root.liveGpuTemp >= 0)
                  width: parent.width
                  spacing: Style.space(14)
                  PlainLabel {
                    visible: root.gpuData && root.gpuData.powerW >= 0
                    text: strings.t("panel.power") + ": " + Number(root.gpuData.powerW || 0).toFixed(1) + "W" + (root.gpuData.powerLimitW > 0 ? " / " + Math.round(root.gpuData.powerLimitW) + "W" : "")
                    font.pixelSize: Style.font.caption
                    opacity: 0.78
                  }
                  PlainLabel {
                    visible: root.gpuData && root.gpuData.clockMhz >= 0
                    text: strings.t("panel.clock") + ": " + (root.gpuData ? root.gpuData.clockMhz : 0) + " MHz"
                    font.pixelSize: Style.font.caption
                    opacity: 0.78
                  }
                  PlainLabel {
                    visible: root.liveGpuTemp >= 0
                    text: strings.t("panel.temp") + ": " + root.liveGpuTemp + "°C"
                    font.pixelSize: Style.font.caption
                    color: root.tempColor(root.liveGpuTemp)
                  }
                }

                PanelSeparator { foreground: Commons.Color.popups.text }

                PlainLabel {
                  width: parent.width
                  text: strings.t("panel.whereGpu")
                  font.pixelSize: Style.font.caption
                  font.bold: true
                  color: Commons.Color.accent
                }

                Repeater {
                  model: root.gpuData && Array.isArray(root.gpuData.processes) ? root.gpuData.processes : []
                  ProcessRow {
                    required property var modelData
                    keyId: "gpu:" + modelData.name
                    procName: modelData.name
                    procCount: modelData.count || 1
                    leadPid: modelData.pid || 0
                    badge: modelData.type || ""
                    primaryStat: modelData.vramMb > 0 ? root.formatMb(modelData.vramMb) : (modelData.gpu > 0 ? modelData.gpu + "%" : "—")
                    secondaryStat: modelData.vramMb > 0 && modelData.gpu > 0 ? modelData.gpu + "% SM" : ""
                    ratio: root.gpuData && root.gpuData.vramTotalMb > 0 && modelData.vramMb > 0
                      ? Math.min(1, modelData.vramMb / root.gpuData.vramTotalMb)
                      : Math.min(1, (modelData.gpu || 0) / 100)
                    fillColor: themePalette.magenta
                  }
                }

                PlainLabel {
                  visible: !root.gpuData || !Array.isArray(root.gpuData.processes) || root.gpuData.processes.length === 0
                  width: parent.width
                  wrapMode: Text.WordWrap
                  text: root.gpuStatus === "sleep"
                    ? strings.t("state.sleep")
                    : (root.gpuStatus === "missing" || root.gpuStatus === "unknown" ? strings.t("state." + root.gpuStatus) : strings.t("panel.noGpuApps"))
                  font.pixelSize: Style.font.caption
                  opacity: 0.65
                }
              }
            }
          }
        }
      }
    }
  }
}
