import QtQuick
import QtQuick.Controls as QQC
import Quickshell
import Quickshell.Services.SystemTray
import qs.Commons
import qs.Commons as Commons
import qs.Ui
import "../widgets/tray" as Tray
import "../widgets/tray/TrayModel.js" as TrayModel

BarWidget {
  id:root
  moduleName:"dwm.overflow"
  property QtObject telemetry:null
  property var barRoot:null
  property var pluginEntries:[]
  property bool opened:false
  signal launch(string id,string monitor)
  readonly property string monitorName:root.QsWindow.window && root.QsWindow.window.screen?root.QsWindow.window.screen.name:""
  readonly property var keyboard:telemetry && telemetry.keyboards[monitorName] ? telemetry.keyboards[monitorName] : ({available:false,label:""})
  readonly property var extraControls:telemetry && telemetry.settings.showPlugins?pluginEntries.filter(function(e){return telemetry.pluginVisible(e.id)}):[]
  readonly property bool hasTrayItems: {
    if(!telemetry || !telemetry.settings.showTray)return false
    var hidden=telemetry.settings.trayHidden || []
    var items=SystemTray.items.values
    for(var i=0;i<items.length;i++)if(items[i].status!==Status.Passive && hidden.indexOf(String(items[i].id || ""))<0 && !TrayModel.ownedByOmarchy(items[i],root.bar?root.bar.layoutConfig:null))return true
    return false
  }
  readonly property bool hasControls:!!telemetry && (telemetry.settings.showIndicators || telemetry.settings.showConnections || extraControls.length>0 || hasTrayItems)
  visible:telemetry && telemetry.modeFor(monitorName)==="full" && telemetry.compactFor(monitorName) && hasControls
  readonly property int openPanelIndicatorWidth:Style.space(12)
  implicitWidth:root.vertical?barSize:Style.bar.statusSlot
  implicitHeight:barSize
  function open(){if(visible)opened=true}
  function close(){opened=false}
  function controlLabel(entry){
    if(entry && entry.label)return entry.label
    var id=entry && entry.id?entry.id:""
    var hostBar=root.barRoot || root.bar
    var meta=hostBar && hostBar.barWidgetRegistry && hostBar.barWidgetRegistry.metadataFor?hostBar.barWidgetRegistry.metadataFor(id):null
    if(meta && meta.displayName)return String(meta.displayName)
    if(id==="omarchy.agents")return strings.t("agents")
    if(id==="crmne.hyprmoncfg")return strings.t("displays")
    return id
  }
  onVisibleChanged:if(!visible)close()
  Commons.Translations {id:strings;directory:Qt.resolvedUrl("i18n")}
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
    id:button
    anchors.fill:parent
    fixedWidth:root.vertical?root.barSize:Style.bar.statusSlot
    fixedHeight:root.barSize
    bar:root.bar;text:"󰇘";labelVisible:false;pressScale:1
    active:root.opened;activeColor:Commons.Color.accent
    tooltipText:strings.t("overflow")
    onPressed:root.opened=!root.opened
    Grid {
      anchors.centerIn:parent
      columns:root.vertical?1:3
      spacing:Style.space(3)
      Repeater {
        model:3
        Rectangle {
          width:Style.space(2);height:width;radius:0
          color:root.opened?Commons.Color.accent:Commons.Color.bar.text
        }
      }
    }
  }
  KeyboardPanel {
    id:panel
    anchorItem:button;bar:root.bar;owner:root;open:root.opened
    contentWidth:fittedContentWidth(Style.space(360))
    contentHeight:fittedContentHeight(panel.loadedContentHeight)
    focusTarget:panel.loadedContent ? panel.loadedContent.focusItem : null
    content: Component {
    Column {
      id:shellCol
      property alias focusItem:shellCol
      width:parent.width
      spacing:Style.space(10)
      Keys.onEscapePressed:root.close()
      Row {
        id:headerRow
        width:parent.width
        spacing:Style.space(6)
        PlainLabel {
          width:parent.width - closeDrawerBtn.width - Style.space(6)
          anchors.verticalCenter:parent.verticalCenter
          text:strings.t("overflow")
          font.pixelSize:Style.font.title
          font.bold:true
          elide:Text.ElideRight
        }
        StateButton {
          id:closeDrawerBtn
          width:Style.space(30)
          height:Style.space(28)
          horizontalPadding:0
          verticalPadding:0
          iconText:"󰅖"
          tooltipText:strings.t("close")
          onClicked:root.close()
        }
      }
      Item {
        width:parent.width
        readonly property real maxScrollHeight:Math.min(Style.space(520), Math.max(Style.space(160), panel.availableCardHeight > 0 ? panel.availableCardHeight - panel.verticalContentInset - headerRow.height - Style.space(18) : Style.space(520)))
        height:Math.min(maxScrollHeight, column.implicitHeight)
        QQC.ScrollView {
          anchors.fill:parent
          contentWidth:availableWidth
          clip:true
          Column {
            id:column
            width:parent.width
            spacing:Style.space(10)
            Column {
              visible:!!root.telemetry && root.telemetry.settings.showIndicators
              width:parent.width
              spacing:Style.space(6)
              Heading { text:strings.t("indicators") }
              Rectangle {
                width:parent.width
                implicitHeight:stateGrid.implicitHeight + Style.space(10)
                radius:0
                border.width:1
                border.color:Qt.alpha(Commons.Color.popups.text, 0.14)
                color:Qt.alpha(Commons.Color.popups.text, 0.03)
                Grid {
                  id:stateGrid
                  anchors.left:parent.left
                  anchors.right:parent.right
                  anchors.top:parent.top
                  anchors.margins:Style.space(5)
                  columns:2
                  spacing:Style.space(6)
                  Repeater {
                    model:root.telemetry && root.telemetry.settings.showIndicators?[{id:"awake",icon:""},{id:"night",icon:"󰔎"},{id:"recording",icon:"󰻂"},{id:"dnd",icon:"󰂛"}]:[]
                    StateButton {
                      required property var modelData
                      width:(stateGrid.width-Style.space(6))/2
                      iconText:modelData.icon
                      text:strings.t("state."+modelData.id)
                      selected:root.telemetry && root.telemetry.state[modelData.id]
                      onClicked:{if(modelData.id==="awake")root.telemetry.toggleIdle();else if(modelData.id==="night")root.telemetry.toggleNight();else if(modelData.id==="dnd")root.telemetry.toggleDnd();else {root.close();root.telemetry.record()}}
                    }
                  }
                }
              }
            }
            Column {
              visible:!!root.telemetry && root.telemetry.settings.showConnections
              width:parent.width
              spacing:Style.space(6)
              Heading { text:strings.t("connections") }
              Rectangle {
                width:parent.width
                implicitHeight:connCol.implicitHeight + Style.space(10)
                radius:0
                border.width:1
                border.color:Qt.alpha(Commons.Color.popups.text, 0.14)
                color:Qt.alpha(Commons.Color.popups.text, 0.03)
                Column {
                  id:connCol
                  anchors.left:parent.left
                  anchors.right:parent.right
                  anchors.top:parent.top
                  anchors.margins:Style.space(5)
                  spacing:Style.space(6)
                  StateButton {
                    visible:root.telemetry && root.telemetry.settings.showConnections && root.keyboard.available
                    width:parent.width
                    iconText:"󰌌"
                    text:strings.t("keyboard").arg(root.keyboard.label)
                    tooltipText:strings.t("keyboardHelp")
                    onClicked:root.launch("omarchy.keyboard-layout",root.monitorName)
                  }
                  Grid {
                    id:connGrid
                    width:parent.width
                    columns:2
                    spacing:Style.space(6)
                    Repeater {
                      model:root.telemetry && root.telemetry.settings.showConnections?[{id:"omarchy.network",icon:"󰤨",label:strings.t("network")},{id:"omarchy.bluetooth",icon:"󰂯",label:"Bluetooth"},{id:"omarchy.audio",icon:"󰕾",label:strings.t("audio")},{id:"omarchy.power",icon:"󰁹",label:strings.t("power")}]:[]
                      StateButton {
                        required property var modelData
                        width:(connGrid.width-Style.space(6))/2
                        iconText:modelData.icon
                        text:root.controlLabel(modelData)
                        onClicked:{root.close();root.launch(modelData.id,root.monitorName)}
                      }
                    }
                  }
                }
              }
            }
            Column {
              visible:root.extraControls.length > 0
              width:parent.width
              spacing:Style.space(6)
              Heading { text:strings.t("plugins") }
              Rectangle {
                width:parent.width
                implicitHeight:extrasGrid.implicitHeight + Style.space(10)
                radius:0
                border.width:1
                border.color:Qt.alpha(Commons.Color.popups.text, 0.14)
                color:Qt.alpha(Commons.Color.popups.text, 0.03)
                Grid {
                  id:extrasGrid
                  anchors.left:parent.left
                  anchors.right:parent.right
                  anchors.top:parent.top
                  anchors.margins:Style.space(5)
                  columns:root.extraControls.length > 1 ? 2 : 1
                  spacing:Style.space(6)
                  Repeater {
                    model:root.extraControls
                    StateButton {
                      required property var modelData
                      width:extrasGrid.columns > 1 ? (extrasGrid.width - Style.space(6)) / 2 : extrasGrid.width
                      text:root.controlLabel(modelData)
                      onClicked:{root.close();root.launch(modelData.id,root.monitorName)}
                    }
                  }
                }
              }
            }
            Column {
              visible:root.hasTrayItems
              width:parent.width
              spacing:Style.space(6)
              Heading { text:strings.t("trayItems") }
              Rectangle {
                width:parent.width
                implicitHeight:trayBox.implicitHeight + Style.space(10)
                radius:0
                border.width:1
                border.color:Qt.alpha(Commons.Color.popups.text, 0.14)
                color:Qt.alpha(Commons.Color.popups.text, 0.03)
                Tray.Tray {
                  id:trayBox
                  anchors.left:parent.left
                  anchors.top:parent.top
                  anchors.margins:Style.space(5)
                  bar:root.bar
                  telemetry:root.telemetry
                  inDrawer:true
                  drawerAnchor:button
                  drawerOwner:root
                  settings:({})
                  width:Math.min(implicitWidth, parent.width - Style.space(10))
                  height:implicitHeight
                }
              }
            }
          }
        }
      }
    }
    }
  }
}
