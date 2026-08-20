import QtQuick
import QtQuick.Dialogs
import Quickshell
import Quickshell.Io
import qs.Commons
import qs.Ui

Panel {
  id: root
  moduleName: "io.github.cbullard.github-actions"
  manageIpc: false

  property var anchorItem: null
  property var hostWidget: null

  readonly property string backend: localPath(Qt.resolvedUrl("backend-go"))
  property string overallState: "idle"
  property string presentationState: "idle"
  property string lastFingerprint: ""
  property bool statusSeen: false
  property var runs: []
  property var selectedRepos: []
  property string projectRoot: ""
  property string errorText: ""
  property bool initialized: false
  property string currentTab: "status"

  readonly property color foreground: bar ? bar.foreground : Color.foreground
  readonly property color urgent: bar ? bar.urgent : Color.urgent
  readonly property color runningColor: "#d29922"
  readonly property color successColor: "#3fb950"
  readonly property color stateColor: presentationState === "failure" ? urgent
    : presentationState === "success" ? successColor
    : presentationState === "running" ? runningColor
    : foreground
  readonly property string stateIcon: "󰊤"

  function open() {
    root.controller.show()
  }

  function close() {
    root.controller.hide()
  }

  function switchPanel(direction) {
    if (root.bar && typeof root.bar.switchPanelFrom === "function")
      return root.bar.switchPanelFrom(root.hostWidget || root, direction)
    return false
  }

  function loadConfig() {
    if (!configProcess.running) configProcess.running = true
  }

  function refresh() {
    if (!statusProcess.running) statusProcess.running = true
  }

  function fingerprint(items) {
    var parts = []
    for (var i = 0; i < items.length; i++)
      parts.push(String(items[i].repo || "") + ":" + String(items[i].id || "") + ":" + String(items[i].state || ""))
    return parts.join("|")
  }

  function applyStatus(value) {
    var nextState = value.state || "idle"
    var nextRuns = value.runs || []
    var nextFingerprint = fingerprint(nextRuns)
    var changed = statusSeen && nextFingerprint !== lastFingerprint

    overallState = nextState
    runs = nextRuns
    errorText = value.error || ""

    if (nextState === "running") {
      presentationState = "running"
      successDisplayTimer.stop()
    } else if (nextState === "failure") {
      presentationState = "failure"
      successDisplayTimer.stop()
    } else if (nextState === "success" && (presentationState === "running" || changed)) {
      presentationState = "success"
      successDisplayTimer.restart()
    } else if (nextState === "idle") {
      presentationState = "idle"
      successDisplayTimer.stop()
    }

    lastFingerprint = nextFingerprint
    statusSeen = true
  }

  function acknowledgeSuccess() {
    if (presentationState === "success") {
      presentationState = "idle"
      successDisplayTimer.stop()
    }
  }

  function saveRoot(path) {
    var clean = String(path || "").trim()
    projectRoot = clean
    rootProcess.command = [backend, "set-root", clean]
    rootProcess.running = true
  }

  function localPath(url) {
    return decodeURIComponent(String(url || "").replace(/^file:\/\//, ""))
  }

  function saveSelections(values) {
    selectedRepos = values
    selectionProcess.command = [backend, "set-selections", JSON.stringify(values)]
    selectionProcess.running = true
  }

  function stateLabel(state) {
    if (state === "running") return "Running"
    if (state === "success") return "Passed"
    if (state === "none") return "No runs"
    if (state === "idle") return "Not configured"
    if (state === "cancelled") return "Cancelled"
    if (state === "timed_out") return "Timed out"
    if (state === "error") return "Unavailable"
    return "Failed"
  }

  function statusLabel(run) {
    var label = stateLabel(run.state)
    if (run.status !== "completed" || !run.updatedAt) return label

    var completedAt = new Date(run.updatedAt)
    if (isNaN(completedAt.getTime())) return label
    return label + " at " + Qt.formatTime(completedAt, "h:mm AP")
  }

  function runColor(state) {
    if (state === "running") return runningColor
    if (state === "success") return successColor
    if (state === "none") return Qt.darker(foreground, 1.6)
    return urgent
  }

  Component.onCompleted: loadConfig()
  onOpenedChanged: if (opened) {
    currentTab = "status"
    refresh()
  }

  Timer {
    interval: root.overallState === "running" ? 15000 : 120000
    running: root.initialized
    repeat: true
    triggeredOnStart: true
    onTriggered: root.refresh()
  }

  Timer {
    id: successDisplayTimer
    interval: 300000
    repeat: false
    onTriggered: root.presentationState = "idle"
  }

  Process {
    id: configProcess
    command: [root.backend, "config"]
    stdout: StdioCollector {
      id: configOutput
      waitForEnd: true
      onStreamFinished: {
        try {
          var value = JSON.parse(text)
          root.selectedRepos = value.selected || []
          root.projectRoot = value.roots && value.roots.length ? value.roots[0] : ""
          root.initialized = true
        } catch (error) {
          root.errorText = "Could not read plugin configuration"
        }
      }
    }
    onExited: function(code) { if (code === 0) root.refresh() }
  }

  Process {
    id: statusProcess
    command: [root.backend, "status"]
    stdout: StdioCollector {
      id: statusOutput
      waitForEnd: true
      onStreamFinished: {
        try {
          var value = JSON.parse(text)
          root.applyStatus(value)
        } catch (error) {
          root.errorText = "Could not read GitHub Actions status"
        }
      }
    }
    stderr: StdioCollector { id: statusError; waitForEnd: true }
    onExited: function(code) {
      if (code !== 0 && root.errorText === "")
        root.errorText = String(statusError.text || "GitHub query failed").trim()
    }
  }

  Process {
    id: selectionProcess
    command: []
    onExited: function(code) {
      if (code === 0) root.refresh()
      else root.errorText = "Could not save repository selections"
    }
  }

  Process {
    id: rootProcess
    command: []
    onExited: function(code) {
      if (code === 0) repoPicker.refresh()
      else root.errorText = "Could not save project folder"
    }
  }

  FolderDialog {
    id: folderPicker
    title: "Choose project folder"
    onAccepted: root.saveRoot(root.localPath(selectedFolder))
  }

  KeyboardPanel {
    id: panel
    anchorItem: root.anchorItem
    owner: root.hostWidget || root
    bar: root.bar
    open: root.opened
    contentWidth: panel.fittedContentWidth(Style.space(420))
    contentHeight: panel.fittedContentHeight(content.implicitHeight + Style.space(24), Style.space(590))

    Flickable {
      anchors.fill: parent
      contentWidth: width
      contentHeight: content.implicitHeight + Style.space(24)
      clip: true
      boundsBehavior: Flickable.StopAtBounds

      Column {
        id: content
        width: parent.width
        spacing: Style.spacing.lg

        Row {
          width: parent.width
          spacing: Style.spacing.md

          Text {
            width: parent.width - refreshButton.width - parent.spacing
            text: "GitHub Actions"
            color: root.foreground
            font.family: Style.font.family
            font.pixelSize: Style.font.title
            font.bold: true
          }

          PanelActionButton {
            id: refreshButton
            iconText: "󰑐"
            tooltipText: "Refresh"
            foreground: root.foreground
            onClicked: root.refresh()
          }
        }

        Row {
          width: parent.width
          spacing: Style.spacing.md

          Button {
            width: (parent.width - parent.spacing) / 2
            text: "Status"
            selected: root.currentTab === "status"
            bordered: true
            foreground: root.foreground
            onClicked: root.currentTab = "status"
          }

          Button {
            width: (parent.width - parent.spacing) / 2
            text: "Setup"
            selected: root.currentTab === "setup"
            bordered: true
            foreground: root.foreground
            onClicked: root.currentTab = "setup"
          }
        }

        Text {
          visible: root.errorText !== ""
          width: parent.width
          text: root.errorText
          color: root.urgent
          font.family: Style.font.family
          font.pixelSize: Style.font.caption
          wrapMode: Text.WordWrap
        }

        Column {
          id: statusPage
          visible: root.currentTab === "status"
          width: parent.width
          spacing: Style.spacing.lg

          Text {
            width: parent.width
            text: root.selectedRepos.length === 0
              ? "No repositories are being watched. Open Setup to choose some."
              : root.stateLabel(root.overallState) + " · watching " + root.selectedRepos.length
            color: root.stateColor
            font.family: Style.font.family
            font.pixelSize: Style.font.body
            wrapMode: Text.WordWrap
          }

          Text {
            visible: root.runs.length === 0 && root.selectedRepos.length > 0
            width: parent.width
            text: "No workflow runs found yet."
            color: Qt.darker(root.foreground, 1.5)
            font.family: Style.font.family
            font.pixelSize: Style.font.body
          }

          PanelSectionHeader {
            visible: root.runs.length > 0
            text: "RECENT ACTIONS"
            foreground: root.foreground
          }

          Repeater {
            model: root.runs

            Button {
              required property var modelData
              width: statusPage.width
              leftAlign: true
              bordered: true
              foreground: root.runColor(modelData.state)
              text: modelData.repo + "  ·  " + root.statusLabel(modelData)
                + (modelData.branch ? "  ·  " + modelData.branch : "")
              tooltipText: modelData.workflow || ""
              onClicked: if (modelData.url) Qt.openUrlExternally(modelData.url)
            }
          }
        }

        Column {
          id: setupPage
          visible: root.currentTab === "setup"
          width: parent.width
          spacing: Style.spacing.lg

          PanelSectionHeader {
            text: "PROJECT FOLDER"
            foreground: root.foreground
          }

          Row {
            width: parent.width
            spacing: Style.spacing.md

            TextField {
              id: rootField
              width: parent.width - browseButton.width - parent.spacing
              text: root.projectRoot
              placeholderText: "~/Code"
              foreground: root.foreground
              onEditingFinished: if (text !== root.projectRoot) root.saveRoot(text)
            }

            Button {
              id: browseButton
              text: "Browse"
              bordered: true
              foreground: root.foreground
              onClicked: folderPicker.open()
            }
          }

          MultiSelect {
            id: repoPicker
            width: parent.width
            label: "REPOSITORIES"
            values: root.selectedRepos
            optionsCommand: [root.backend, "options"]
            placeholderText: "Search GitHub repositories…"
            noSelectionText: "Choose repositories"
            emptyText: "No GitHub repositories found"
            foreground: root.foreground
            onChanged: function(values) { root.saveSelections(values) }
          }
        }
      }
    }
  }
}
