import QtQuick
import qs.Commons
import qs.Ui

// Bar icon for the scanner. The panel (Panel.qml) owns the scanner state, the
// scan process and the recent-scans list; this widget only draws the icon.
// Left-click opens the panel, middle-click starts a scan with the current settings.
BarWidget {
  id: root
  moduleName: "io.github.tawman.scansnap"

  function injectPanel() {
    var target = panelLoader.item
    if (!target) return
    if ("bar" in target) target.bar = root.bar
    if ("settings" in target) target.settings = root.settings
    if ("anchorItem" in target) target.anchorItem = button
    if ("hostWidget" in target) target.hostWidget = root
  }

  function togglePanel() {
    if (panelLoader.item && panelLoader.item.toggle) panelLoader.item.toggle()
  }

  // Shape contract for the bar's panel routing (same as omarchy.weather).
  readonly property bool opened: panelLoader.item ? panelLoader.item.opened === true : false
  function open() { if (panelLoader.item && panelLoader.item.openFromHotkey) panelLoader.item.openFromHotkey() }
  function close() { if (panelLoader.item && panelLoader.item.close) panelLoader.item.close() }
  readonly property bool popoutSwitchClosing: panelLoader.item ? panelLoader.item.popoutSwitchClosing === true : false
  function closeForPopoutSwitch() { if (panelLoader.item) panelLoader.item.closeForPopoutSwitch() }

  readonly property var scanner: panelLoader.item

  implicitWidth: button.implicitWidth
  implicitHeight: button.implicitHeight

  onBarChanged: injectPanel()
  onSettingsChanged: injectPanel()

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

  BarIconButton {
    id: button
    anchors.fill: parent
    bar: root.bar
    text: "󰚫"
    labelText: root.scanner && root.scanner.busy && root.scanner.pageCount > 0 ? String(root.scanner.pageCount) : ""
    slotSize: labelText !== "" ? Style.bar.statusSlot * 1.6 : Style.bar.statusSlot
    active: !!root.scanner && root.scanner.busy
    tooltipText: root.scanner && !root.scanner.opened ? root.scanner.tooltip : ""

    onPressed: function(b) {
      if (b === Qt.MiddleButton) { if (root.scanner) root.scanner.startScan() }
      else root.togglePanel()
    }
  }
}
