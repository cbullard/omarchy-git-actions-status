import QtQuick
import Quickshell
import Quickshell.Io
import qs.Commons
import qs.Ui

BarWidget {
  id: root
  moduleName: "io.github.cbullard.github-actions"

  readonly property bool opened: panelLoader.item
    ? panelLoader.item.opened === true
    : false
  readonly property bool popoutSwitchClosing: panelLoader.item
    ? panelLoader.item.popoutSwitchClosing === true
    : false

  function open() {
    if (panelLoader.item) panelLoader.item.open()
  }

  function close() {
    if (panelLoader.item) panelLoader.item.close()
  }

  function toggle() {
    if (panelLoader.item) panelLoader.item.toggle()
  }

  function closeForPopoutSwitch() {
    if (panelLoader.item) panelLoader.item.closeForPopoutSwitch()
  }

  function injectPanel() {
    if (!panelLoader.item) return
    panelLoader.item.bar = root.bar
    panelLoader.item.anchorItem = button
    panelLoader.item.hostWidget = root
  }

  implicitWidth: button.implicitWidth
  implicitHeight: button.implicitHeight

  onBarChanged: injectPanel()

  Loader {
    id: panelLoader
    active: true
    source: Qt.resolvedUrl("Panel.qml")
    visible: false
    onLoaded: {
      root.injectPanel()
      Qt.callLater(root.injectPanel)
    }
  }

  IpcHandler {
    target: root.moduleName

    function open() { root.open() }
    function close() { root.close() }
    function show() { root.open() }
    function hide() { root.close() }
    function toggle() { root.toggle() }
    function refresh() {
      if (panelLoader.item) panelLoader.item.refresh()
    }
  }

  BarIconButton {
    id: button
    anchors.fill: parent
    bar: root.bar
    text: "\uf841"
    foreground: panelLoader.item
      ? panelLoader.item.stateColor
      : (root.bar ? root.bar.barForeground : Color.foreground)
    slotSize: Style.bar.statusSlot
    fontSize: Style.font.icon
    tooltipText: panelLoader.item
      ? panelLoader.item.checkingActive
        ? "Git Actions Status: Checking for actions"
        : "Git Actions Status: " + panelLoader.item.stateLabel(panelLoader.item.presentationState)
      : "Git Actions Status"

    onPressed: function(buttonCode) {
      if (!panelLoader.item) return
      if (buttonCode === Qt.RightButton) {
        panelLoader.item.refresh()
      } else {
        panelLoader.item.acknowledgeSuccess()
        root.toggle()
      }
    }
  }
}
