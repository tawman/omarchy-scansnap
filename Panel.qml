import QtQuick
import Quickshell
import Quickshell.Io
import qs.Commons
import qs.Commons as Commons
import qs.Ui

// ScanSnap panel. Runs the bundled `scansnap` script: to find the scanner, to
// scan (it reports progress as "@..." lines) and to list recent PDFs with
// cached thumbnails. Commands are always argument arrays, never shell strings,
// and everything read back (file names, scanner messages) is shown as plain text.
Panel {
  id: root
  moduleName: "io.github.tawman.scansnap"
  manageIpc: false

  property var anchorItem: null
  property var hostWidget: null
  readonly property var barIdentity: hostWidget || root

  Commons.Translations { id: strings; directory: Qt.resolvedUrl("i18n") }

  readonly property string home: Quickshell.env("HOME") || ""
  readonly property string script: String(Qt.resolvedUrl("scansnap")).replace(/^file:\/\//, "")

  // ------------------------------------------------------------ settings
  readonly property string outputDir: {
    var v = String(setting("outputDir", "~/Documents/ScanSnap")).trim()
    if (v === "" || v.length > 512 || /[\n\r\t]/.test(v)) v = "~/Documents/ScanSnap"
    return v.replace(/^~(?=\/|$)/, home).replace(/\/+$/, "")
  }
  readonly property string shortDir: home !== "" && outputDir.indexOf(home + "/") === 0 ? "~" + outputDir.slice(home.length) : outputDir
  readonly property string ocrLanguage: {
    var v = String(setting("ocrLanguage", "eng")).trim()
    return /^[a-z_]{3,8}(\+[a-z_]{3,8})*$/.test(v) ? v : "eng"
  }
  readonly property int recentCount: Math.max(3, Math.min(12, parseInt(setting("recentCount", 6), 10) || 6))
  // "After a scan" is chosen in the panel and saved to the bar settings, so it sticks.
  property string afterChoice: ""
  readonly property var afterLabels: ({ "viewer": "Open in viewer", "arranger": "Open in PDF Arranger", "none": "Do nothing" })
  readonly property string afterScan: {
    if (afterChoice !== "") return afterChoice
    var v = String(setting("afterScan", "Open in viewer"))
    return v === "Open in PDF Arranger" ? "arranger" : v === "Do nothing" ? "none" : "viewer"
  }
  function setAfterScan(v) {
    if (!(v in afterLabels)) return
    afterChoice = v
    Quickshell.execDetached(["omarchy", "bar", "set", root.moduleName, "afterScan", afterLabels[v]])
  }

  // Panel choices start from the settings and last for the session.
  property string sidesChoice: ""
  property string colorChoice: ""
  property string resChoice: ""
  readonly property string sides: sidesChoice || (String(setting("sides", "Both sides")) === "Front only" ? "front" : "both")
  readonly property string colorMode: colorChoice || ({ "Colour": "color", "Grey": "gray", "Black & white": "bw" })[String(setting("color", "Auto"))] || "auto"
  readonly property string resolution: resChoice || (String(setting("resolution", "300 dpi")).match(/^(150|300|600)/) || ["", "300"])[1]

  // ------------------------------------------------------------ state
  property string scannerName: ""     // e.g. "ScanSnap S1500"
  property bool scannerChecked: false
  property string missingTools: ""
  property bool hasArranger: false

  property string phase: "idle"      // idle | scanning | processing | ocr | saved | error | cancelled
  property int pageCount: 0
  property string message: ""
  property string lastSaved: ""
  property double phaseMs: 0
  property var recent: []
  property double nowMs: Date.now()

  readonly property bool busy: phase === "scanning" || phase === "processing" || phase === "ocr"
  readonly property bool ready: scannerName !== "" && missingTools === ""

  readonly property color good: "#7fb77e"
  readonly property color bad: Commons.Color.urgent
  readonly property color fg: bar ? bar.foreground : Commons.Color.foreground
  readonly property color dim: Qt.darker(fg, 1.5)
  readonly property color accent: Commons.Color.accent

  readonly property string statusLine: {
    if (missingTools !== "") return strings.t("missingTools").arg(missingTools)
    if (phase === "scanning") return pageCount > 0 ? strings.tn("scanningPage", pageCount).arg(pageCount) : strings.t("scanning")
    if (phase === "processing") return strings.t("processing")
    if (phase === "ocr") return strings.t("ocr")
    if (phase === "saved") return strings.tn("saved", pageCount).arg(pageCount)
    if (phase === "error") return message || strings.t("failed")
    if (phase === "cancelled") return strings.t("cancelled")
    if (!scannerChecked) return strings.t("checking")
    return scannerName !== "" ? strings.t("ready") : strings.t("noScanner")
  }
  readonly property color statusColor: phase === "error" || (scannerChecked && scannerName === "" && !busy) || missingTools !== "" ? bad
    : busy ? accent : good

  readonly property string tooltip: busy ? strings.t("tooltip").arg(statusLine) : strings.t("tooltipIdle")

  // ------------------------------------------------------------ open/close
  function openFromHotkey() { root.controller.show(); checkScanner(); refreshRecent() }
  function open() { openFromHotkey() }
  function close() { root.controller.hide() }
  function toggle() { if (root.opened) close(); else openFromHotkey() }
  function switchPanel(direction) {
    if (root.bar && typeof root.bar.switchPanelFrom === "function")
      return root.bar.switchPanelFrom(root.barIdentity, direction)
    return false
  }

  function checkScanner() {
    if (busy) return
    if (!toolsProc.running) toolsProc.running = true
    if (!listProc.running) listProc.running = true
  }
  function refreshRecent() { if (!recentProc.running) recentProc.running = true }

  function scanArgs() {
    var a = ["bash", root.script, "-P", "-o", root.outputDir, "-r", root.resolution, "-l", root.ocrLanguage]
    if (root.sides === "front") a.push("-s")
    if (root.colorMode === "gray") a.push("-g")
    else if (root.colorMode === "bw") a.push("-b")
    return a
  }

  function startScan() {
    if (busy || scanProc.running) return   // a cancelled scan may still be shutting down
    phase = "scanning"; pageCount = 0; message = ""; phaseMs = Date.now()
    scanProc.command = scanArgs()
    scanProc.running = true
  }
  // Cancel asks the script to stop (it stops its own workers); if it hasn't exited
  // after a grace period, it is killed.
  function cancelScan() {
    if (!scanProc.running) return
    scanProc.signal(15)
    killTimer.restart()
  }
  Timer { id: killTimer; interval: 10000; onTriggered: if (scanProc.running) scanProc.signal(9) }
  // Backstop past the script's own one-hour deadline.
  Timer {
    interval: 65 * 60 * 1000
    running: scanProc.running
    onTriggered: { root.message = strings.t("timedOut"); root.cancelScan() }
  }
  // The recent list has its own limits in the script; this one stops a stuck refresh.
  Timer {
    interval: 60000
    running: recentProc.running
    onTriggered: { recentProc.signal(15); recentKillTimer.restart() }
  }
  Timer { id: recentKillTimer; interval: 5000; onTriggered: if (recentProc.running) recentProc.signal(9) }

  // Notifications and labels get plain text only: strip anything markup-shaped.
  function plain(s) { return String(s || "").replace(/[<>&]/g, "").slice(0, 200) }

  function handleLine(line) {
    line = String(line)
    if (line.indexOf("@status ") === 0) {
      var p = line.slice(8).trim()
      if (p === "scanning" || p === "processing" || p === "ocr") { phase = p; phaseMs = Date.now() }
    } else if (line.indexOf("@page ") === 0) {
      var n = parseInt(line.slice(6), 10)
      if (isFinite(n) && n >= 0 && n < 10000) pageCount = n
    } else if (line.indexOf("@saved ") === 0) {
      var rest = line.slice(7), tab = rest.indexOf("\t")
      var pages = parseInt(rest.slice(0, tab), 10)
      var path = rest.slice(tab + 1)
      if (tab > 0 && path.indexOf(root.outputDir + "/") === 0) {
        pageCount = isFinite(pages) ? pages : pageCount
        lastSaved = path
        phase = "saved"; phaseMs = Date.now()
        afterSaved(path)
      }
    } else if (line.indexOf("@error ") === 0) {
      var msg = plain(line.slice(7))
      if (msg === "Cancelled") { phase = "cancelled" } else { phase = "error"; message = msg }
      phaseMs = Date.now()
    }
  }

  function afterSaved(path) {
    refreshRecent()
    if (root.afterScan === "arranger" && root.hasArranger) Quickshell.execDetached(["pdfarranger", path])
    else if (root.afterScan !== "none") Quickshell.execDetached(["xdg-open", path])
  }

  function openFile(path) { Quickshell.execDetached(["xdg-open", path]) }
  function editFile(path) { Quickshell.execDetached(["pdfarranger", path]) }
  function openFolder() { Quickshell.execDetached(["xdg-open", root.outputDir]) }
  function copyPath(path) { Quickshell.execDetached(["wl-copy", "--", path]) }

  // Delete = move to the desktop Trash (recoverable), after the shell's own
  // confirmation dialog (the one Omarchy uses for deleting clipboard history).
  property string pendingDelete: ""
  function deleteClicked(path) { if (path.indexOf(root.outputDir + "/") === 0) pendingDelete = path }
  function cancelDelete() { pendingDelete = "" }
  function confirmDelete() {
    var path = pendingDelete
    pendingDelete = ""
    if (path === "" || trashProc.running) return
    if (lastSaved === path) lastSaved = ""
    trashProc.command = ["gio", "trash", "--", path]
    trashProc.running = true
  }
  onOpenedChanged: if (!opened) pendingDelete = ""
  Process {
    id: trashProc
    onExited: function(code) {
      if (code !== 0) Quickshell.execDetached(["notify-send", "-a", "ScanSnap", "ScanSnap", strings.t("deleteFailed")])
      root.refreshRecent()
    }
  }

  function baseName(path) { return String(path).replace(/^.*\//, "") }
  function sizeText(bytes) {
    var b = Number(bytes) || 0
    if (b >= 1048576) return Commons.I18n.formatNumber(Number((b / 1048576).toFixed(1))) + " MB"
    return Commons.I18n.formatNumber(Math.max(1, Math.round(b / 1024))) + " KB"
  }
  function ageText(sec) {
    var d = Math.max(0, Math.floor(nowMs / 1000 - sec))
    if (d < 60) return strings.t("justNow")
    if (d < 3600) return strings.tn("minutesAgo", Math.floor(d / 60)).arg(Math.floor(d / 60))
    if (d < 86400) return strings.tn("hoursAgo", Math.floor(d / 3600)).arg(Math.floor(d / 3600))
    var dt = new Date(sec * 1000), loc = Qt.locale(Commons.I18n.formatLocale)
    return dt.getFullYear() === new Date(nowMs).getFullYear()
      ? dt.toLocaleString(loc, "MMM d, h:mm ap") : dt.toLocaleDateString(loc, "MMM d, yyyy")
  }

  // ------------------------------------------------------------ processes
  // Which required tools are missing, and whether PDF Arranger is available.
  Process {
    id: toolsProc
    command: ["sh", "-c", "for t in scanimage magick tesseract; do command -v \"$t\" >/dev/null || echo \"missing $t\"; done; command -v pdfarranger >/dev/null && echo has-arranger; true"]
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: {
        var miss = [], lines = String(text || "").split("\n")
        root.hasArranger = false
        for (var i = 0; i < lines.length; i++) {
          if (lines[i].indexOf("missing ") === 0) miss.push(lines[i].slice(8))
          else if (lines[i] === "has-arranger") root.hasArranger = true
        }
        root.missingTools = miss.join(", ")
      }
    }
  }

  // `scanimage -L` lines look like: device `fujitsu:ScanSnap S1500:66519' is a FUJITSU ScanSnap S1500 scanner
  Process {
    id: listProc
    command: ["scanimage", "-L"]
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: {
        var name = ""
        var lines = String(text || "").split("\n")
        for (var i = 0; i < lines.length && i < 50; i++) {
          var m = lines[i].match(/^device `fujitsu:([^:']{1,64})/)
          if (m) { name = m[1]; break }
        }
        root.scannerName = name
        root.scannerChecked = true
      }
    }
    onExited: function(code) { if (code !== 0) root.scannerChecked = true }
  }

  Process {
    id: scanProc
    stdout: SplitParser { onRead: function(line) { root.handleLine(line) } }
    onExited: function(code) {
      killTimer.stop()   // armed for this run only: never let it reach the next scan
      if (root.busy) {
        root.phase = (code === 130 || code === 143 || code === 137) && root.message === "" ? "cancelled" : "error"
        if (root.phase === "error" && root.message === "") root.message = strings.t("failed")
        root.phaseMs = Date.now()
      }
      if (root.phase === "error" && !root.opened)
        Quickshell.execDetached(["notify-send", "-a", "ScanSnap", "ScanSnap", root.plain(root.message)])
      if (root.phase === "error") root.checkScanner()
    }
  }

  Process {
    id: recentProc
    command: ["bash", root.script, "-R", String(root.recentCount), "-o", root.outputDir]
    onExited: recentKillTimer.stop()   // armed for this refresh only
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: {
        var out = [], lines = String(text || "").split("\n")
        for (var i = 0; i < lines.length && out.length < root.recentCount; i++) {
          var f = lines[i].split("\t")
          if (f.length !== 5 || f[4].indexOf(root.outputDir + "/") !== 0) continue
          out.push({
            mtime: parseInt(f[0], 10) || 0,
            size: parseInt(f[1], 10) || 0,
            pages: parseInt(f[2], 10) || 0,
            thumb: /^\/[^\n]*\.png$/.test(f[3]) ? f[3] : "",
            path: f[4]
          })
        }
        root.recent = out
      }
    }
  }

  Timer {
    interval: 30000
    running: root.opened
    repeat: true
    onTriggered: { root.nowMs = Date.now(); root.refreshRecent() }
  }
  // Settle "Saved" / "Scan failed" back to the ready line after a while.
  Timer {
    interval: 15000
    running: root.phase === "saved" || root.phase === "cancelled"
    onTriggered: root.phase = "idle"
  }
  onOutputDirChanged: refreshRecent()
  Component.onCompleted: { checkScanner(); refreshRecent() }

  // ------------------------------------------------------------ view
  component Label: Text {
    textFormat: Text.PlainText
    color: root.fg
    font.family: root.bar ? root.bar.fontFamily : Style.font.family
    font.pixelSize: Style.font.body
  }

  component Section: Label {
    color: root.dim
    font.pixelSize: Style.font.caption
    font.letterSpacing: 1
  }

  KeyboardPanel {
    id: panel
    anchorItem: root.anchorItem
    owner: root.barIdentity
    bar: root.bar
    open: root.opened
    centerOnBar: false
    focusTarget: panel.loadedContent
    contentWidth: panel.fittedContentWidth(Style.space(440))
    contentHeight: panel.fittedContentHeight(panel.loadedContentHeight)

    content: PanelKeyCatcher {
      implicitHeight: column.implicitHeight
      anchors.fill: parent
      onCloseRequested: root.close()
      onTabRequested: function(direction) { root.switchPanel(direction) }
      blocked: root.pendingDelete !== ""
      Keys.onReturnPressed: if (!root.busy && root.pendingDelete === "") root.startScan()

      Column {
        id: column
        width: parent.width
        spacing: Style.space(16)

        // ---- Header: scanner and status.
        Row {
          width: parent.width
          spacing: Style.space(14)

          Label {
            id: glyph
            text: "󰚫"
            font.pixelSize: Style.font.display
            color: root.busy ? root.accent : root.fg
            anchors.verticalCenter: parent.verticalCenter
            SequentialAnimation on opacity {
              running: root.busy && !Style.reduceMotion
              loops: Animation.Infinite
              NumberAnimation { to: 0.4; duration: Style.duration(700); easing.type: Easing.InOutSine }
              NumberAnimation { to: 1; duration: Style.duration(700); easing.type: Easing.InOutSine }
            }
            onVisibleChanged: opacity = 1
          }

          Column {
            width: parent.width - glyph.width - parent.spacing
            anchors.verticalCenter: parent.verticalCenter
            spacing: Style.space(6)
            Label {
              width: parent.width
              text: [strings.t("title"), root.scannerName].filter(function(x) { return x !== "" }).join("  ·  ")
              color: root.dim
              font.pixelSize: Style.font.caption
              font.letterSpacing: 2
              elide: Text.ElideRight
            }
            Row {
              spacing: Style.space(8)
              width: parent.width
              Rectangle {
                width: Style.space(9); height: width; radius: width / 2
                anchors.verticalCenter: parent.verticalCenter
                color: root.statusColor
              }
              Label {
                width: parent.width - Style.space(17)
                text: root.statusLine
                font.pixelSize: Style.font.title
                font.bold: true
                color: root.phase === "error" ? root.bad : root.fg
                elide: Text.ElideRight
              }
            }
            Label {
              visible: !root.busy && root.phase !== "saved" && (root.missingTools !== "" || (root.scannerChecked && root.scannerName === ""))
              width: parent.width
              text: root.missingTools !== "" ? strings.t("missingToolsHint") : strings.t("noScannerHint")
              color: root.dim
              wrapMode: Text.WordWrap
            }
          }
        }

        // ---- Options.
        Grid {
          id: options
          width: parent.width
          columns: 2
          columnSpacing: Style.space(14)
          rowSpacing: Style.space(10)
          enabled: !root.busy
          opacity: enabled ? 1 : 0.5

          Section { text: strings.t("sides"); height: sidesGroup.height; verticalAlignment: Text.AlignVCenter }
          ButtonGroup {
            id: sidesGroup
            options: [{ value: "both", label: strings.t("bothSides") }, { value: "front", label: strings.t("frontOnly") }]
            value: root.sides
            onChanged: function(v) { root.sidesChoice = v }
          }

          Section { text: strings.t("color"); height: colorGroup.height; verticalAlignment: Text.AlignVCenter }
          ButtonGroup {
            id: colorGroup
            options: [{ value: "auto", label: strings.t("auto") }, { value: "color", label: strings.t("colour") },
                      { value: "gray", label: strings.t("grey") }, { value: "bw", label: strings.t("bw") }]
            value: root.colorMode
            onChanged: function(v) { root.colorChoice = v }
          }

          Section { text: strings.t("quality"); height: resGroup.height; verticalAlignment: Text.AlignVCenter }
          ButtonGroup {
            id: resGroup
            options: [{ value: "150", label: "150" }, { value: "300", label: "300 dpi" }, { value: "600", label: "600" }]
            value: root.resolution
            onChanged: function(v) { root.resChoice = v }
          }

          Section { text: strings.t("afterScan"); height: afterGroup.height; verticalAlignment: Text.AlignVCenter }
          ButtonGroup {
            id: afterGroup
            options: [{ value: "viewer", label: strings.t("afterViewer") }]
              .concat(root.hasArranger ? [{ value: "arranger", label: strings.t("afterArranger") }] : [])
              .concat([{ value: "none", label: strings.t("afterNothing") }])
            value: root.afterScan
            onChanged: function(v) { root.setAfterScan(v) }
          }
        }

        // ---- Scan / cancel.
        Button {
          width: parent.width
          bordered: true
          enabled: root.busy || root.ready
          text: root.busy ? strings.t("cancel") : strings.t("scan")
          iconText: root.busy ? "󰜺" : "󰚫"
          iconSpinning: false
          tooltipText: root.busy ? "" : strings.t("middleClickHint")
          onClicked: root.busy ? root.cancelScan() : root.startScan()
        }

        PanelSeparator { width: parent.width }

        // ---- Recent scans.
        Item {
          width: parent.width
          height: recentHeader.implicitHeight
          Section { id: recentHeader; text: strings.t("recent"); anchors.verticalCenter: parent.verticalCenter }
          Row {
            anchors.right: parent.right
            anchors.verticalCenter: parent.verticalCenter
            spacing: Style.space(4)
            PanelActionButton { iconText: "󰑐"; tooltipText: strings.t("refresh"); foreground: root.dim; onClicked: root.refreshRecent() }
            PanelActionButton { iconText: "󰉋"; tooltipText: strings.t("openFolder"); foreground: root.dim; onClicked: root.openFolder() }
          }
        }

        Label {
          visible: root.recent.length === 0
          width: parent.width
          text: strings.t("noScans").arg(root.shortDir)
          color: root.dim
          wrapMode: Text.WordWrap
        }

        Column {
          width: parent.width
          spacing: Style.space(6)
          visible: root.recent.length > 0

          Repeater {
            model: root.recent
            Rectangle {
              id: rowItem
              required property var modelData
              width: parent.width
              height: Style.space(64)
              radius: Style.cornerRadius
              color: rowMouse.containsMouse ? Qt.rgba(root.fg.r, root.fg.g, root.fg.b, 0.07) : "transparent"
              border.width: modelData.path === root.lastSaved ? 1 : 0
              border.color: Qt.rgba(root.accent.r, root.accent.g, root.accent.b, 0.6)

              MouseArea {
                id: rowMouse
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: root.openFile(rowItem.modelData.path)
              }

              Rectangle {
                id: thumbBox
                x: Style.space(6)
                anchors.verticalCenter: parent.verticalCenter
                width: Style.space(40); height: Style.space(52)
                color: Qt.rgba(root.fg.r, root.fg.g, root.fg.b, 0.08)
                radius: Math.min(4, Style.cornerRadius)
                clip: true
                Image {
                  anchors.fill: parent
                  source: rowItem.modelData.thumb !== "" ? "file://" + rowItem.modelData.thumb : ""
                  fillMode: Image.PreserveAspectCrop
                  horizontalAlignment: Image.AlignHCenter
                  verticalAlignment: Image.AlignTop
                  asynchronous: true
                  cache: false
                  sourceSize.width: 80
                }
                Label {
                  anchors.centerIn: parent
                  visible: rowItem.modelData.thumb === ""
                  text: "󰈦"
                  color: root.dim
                }
              }

              Column {
                anchors.left: thumbBox.right
                anchors.leftMargin: Style.space(12)
                anchors.right: actions.left
                anchors.rightMargin: Style.space(8)
                anchors.verticalCenter: parent.verticalCenter
                spacing: Style.space(4)
                Label {
                  width: parent.width
                  text: root.baseName(rowItem.modelData.path)
                  elide: Text.ElideMiddle
                }
                Label {
                  width: parent.width
                  text: [rowItem.modelData.pages > 0 ? strings.tn("pages", rowItem.modelData.pages).arg(rowItem.modelData.pages) : "",
                         root.sizeText(rowItem.modelData.size), root.ageText(rowItem.modelData.mtime)]
                        .filter(function(x) { return x !== "" }).join("  ·  ")
                  color: root.dim
                  font.pixelSize: Style.font.caption
                  elide: Text.ElideRight
                }
              }

              Row {
                id: actions
                anchors.right: parent.right
                anchors.rightMargin: Style.space(4)
                anchors.verticalCenter: parent.verticalCenter
                spacing: Style.space(2)
                PanelActionButton {
                  visible: root.hasArranger
                  iconText: "󰏫"; tooltipText: strings.t("edit"); foreground: root.dim
                  onClicked: root.editFile(rowItem.modelData.path)
                }
                PanelActionButton {
                  iconText: "󰆏"; tooltipText: strings.t("copyPath"); foreground: root.dim
                  onClicked: root.copyPath(rowItem.modelData.path)
                }
                PanelActionButton {
                  iconText: "󰩺"
                  tooltipText: strings.t("delete")
                  foreground: root.dim
                  hoverColor: root.bad
                  onClicked: root.deleteClicked(rowItem.modelData.path)
                }
              }
            }
          }
        }

        Label {
          width: parent.width
          horizontalAlignment: Text.AlignRight
          text: root.shortDir
          color: Qt.darker(root.fg, 2.0)
          font.pixelSize: Style.font.caption
          elide: Text.ElideLeft
        }
      }

      // Delete confirmation over the panel: Esc or a click outside cancels, Enter confirms.
      ConfirmDialog {
        id: deleteConfirm
        anchors.fill: parent
        z: 10
        opened: root.pendingDelete !== ""
        focus: opened
        selectedIndex: 1
        message: strings.t("deleteMessage").arg(root.baseName(root.pendingDelete))
        confirmText: strings.t("deleteConfirm")
        foreground: root.fg
        selectedText: root.bad
        fontFamily: root.bar ? root.bar.fontFamily : Style.font.family
        onCanceled: root.cancelDelete()
        onConfirmed: root.confirmDelete()
        onOpenedChanged: if (opened) { selectedIndex = 1; forceActiveFocus() }
        Keys.onPressed: function(event) { event.accepted = deleteConfirm.handleKey(event) }
      }
    }
  }
}
