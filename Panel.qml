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
  property string monitoringMode: "hybrid"
  property int pollingInterval: 120
  property int activePollingInterval: 15
  property int pushDetectionTimeout: 90
  property string triggerPath: ""
  property var hookStatus: ({ "installed": [], "conflicts": [] })
  property bool triggerWatcherReady: false
  property double lastTriggerTimestamp: 0
  property bool pushDetectionActive: false
  property bool manualChecking: false
  property bool pushRunDetected: false
  property string pushRepository: ""
  property string pushBaselineId: ""
  property double pushDeadline: 0

  readonly property color foreground: bar ? bar.foreground : Color.foreground
  readonly property color urgent: bar ? bar.urgent : Color.urgent
  readonly property color checkingColor: "#22d3ee"
  readonly property color runningColor: "#d29922"
  readonly property color successColor: "#3fb950"
  readonly property bool checkingActive: manualChecking
    || (pushDetectionActive && !pushRunDetected)
  readonly property color stateColor: checkingActive ? checkingColor
    : presentationState === "failure" ? urgent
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

  function applyConfig(value) {
    selectedRepos = value.selected || []
    projectRoot = value.roots && value.roots.length ? value.roots[0] : ""
    monitoringMode = value.monitoringMode || "hybrid"
    pollingInterval = Number(value.pollingInterval || 120)
    activePollingInterval = Number(value.activePollingInterval || 15)
    pushDetectionTimeout = Number(value.pushDetectionTimeout || 90)
    triggerPath = value.triggerPath || ""
    hookStatus = value.hooks || ({ "installed": [], "conflicts": [] })
    initialized = true
  }

  function saveMonitoring() {
    if (monitoringProcess.running) return
    monitoringProcess.command = [backend, "set-monitoring", monitoringMode,
      String(pollingInterval), String(activePollingInterval), String(pushDetectionTimeout)]
    monitoringProcess.running = true
  }

  function refresh() {
    if (!statusProcess.running) statusProcess.running = true
  }

  function manualRefresh() {
    manualChecking = true
    refresh()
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
    updatePushDetection(nextRuns)
  }

  function runForRepository(items, repository) {
    for (var i = 0; i < items.length; i++)
      if (String(items[i].repo || "") === repository) return items[i]
    return null
  }

  function updatePushDetection(items) {
    if (!pushDetectionActive) return
    var item = runForRepository(items, pushRepository)
    var id = item ? String(item.id || "") : ""
    var isNewRun = id !== "" && id !== pushBaselineId

    if (isNewRun && item.state === "running") {
      pushRunDetected = true
      pushPollTimer.restart()
    } else if (isNewRun && item.state !== "running") {
      stopPushDetection()
    } else if (Date.now() >= pushDeadline) {
      stopPushDetection()
    }
  }

  function stopPushDetection() {
    pushDetectionActive = false
    pushRunDetected = false
    pushRepository = ""
    pushBaselineId = ""
    pushPollTimer.stop()
  }

  function handlePushTrigger(payload) {
    var timestamp = Number(payload.timestamp || 0)
    if (!triggerWatcherReady) {
      lastTriggerTimestamp = timestamp
      triggerWatcherReady = true
      return
    }
    if (timestamp <= lastTriggerTimestamp) return
    lastTriggerTimestamp = timestamp
    if (monitoringMode === "interval") return

    var repository = String(payload.repo || "")
    if (repository === "" || selectedRepos.indexOf(repository) < 0) return
    var current = runForRepository(runs, repository)
    pushRepository = repository
    pushBaselineId = current ? String(current.id || "") : ""
    pushDeadline = Date.now() + pushDetectionTimeout * 1000
    pushRunDetected = false
    pushDetectionActive = true
    pushPollTimer.restart()
  }

  function normalPollingInterval() {
    if (overallState === "running") return activePollingInterval * 1000
    if (monitoringMode === "interval" || monitoringMode === "hybrid")
      return pollingInterval * 1000
    return 0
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
    if (state === "idle") return "Idle"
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

  function recentActionLabel(run) {
    var repositoryLine = run.repo + (run.branch ? "  ·  " + run.branch : "")
    return repositoryLine + "\n" + statusLabel(run)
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
    interval: root.normalPollingInterval()
    running: root.initialized && !root.pushDetectionActive && interval > 0
    repeat: true
    triggeredOnStart: true
    onTriggered: root.refresh()
  }

  Timer {
    id: pushPollTimer
    interval: root.pushRunDetected ? root.activePollingInterval * 1000 : 5000
    running: root.pushDetectionActive
    repeat: true
    triggeredOnStart: false
    onTriggered: {
      if (Date.now() >= root.pushDeadline) root.stopPushDetection()
      else root.refresh()
    }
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
          root.applyConfig(value)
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
      root.manualChecking = false
      if (code !== 0 && root.errorText === "")
        root.errorText = String(statusError.text || "GitHub query failed").trim()
    }
  }

  Process {
    id: monitoringProcess
    command: []
    stdout: StdioCollector {
      id: monitoringOutput
      waitForEnd: true
      onStreamFinished: {
        try { root.applyConfig(JSON.parse(text)) }
        catch (error) { root.errorText = "Could not read monitoring settings" }
      }
    }
    onExited: function(code) {
      if (code !== 0) root.errorText = "Could not save monitoring settings"
    }
  }

  FileView {
    id: pushTriggerFile
    path: root.triggerPath
    watchChanges: true
    printErrors: false
    onLoaded: {
      try { root.handlePushTrigger(JSON.parse(text())) }
      catch (error) { }
    }
    onFileChanged: reload()
  }

  Process {
    id: selectionProcess
    command: []
    onExited: function(code) {
      if (code === 0) {
        root.loadConfig()
        root.refresh()
      }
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
            text: "GitHub Actions Status"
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
            onClicked: root.manualRefresh()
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
            text: root.manualChecking
              ? "Checking for actions"
              : root.pushDetectionActive && !root.pushRunDetected
              ? "Checking after push · " + root.pushRepository
              : root.selectedRepos.length === 0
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
              text: root.recentActionLabel(modelData)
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

          PanelSectionHeader {
            text: "MONITORING"
            foreground: root.foreground
          }

          Dropdown {
            width: parent.width
            label: "MODE"
            value: root.monitoringMode
            options: [
              { value: "hybrid", label: "On push + scheduled polling" },
              { value: "push", label: "On push only" },
              { value: "interval", label: "Scheduled polling only" }
            ]
            foreground: root.foreground
            onChanged: function(value) {
              root.monitoringMode = value
              root.saveMonitoring()
            }
          }

          Dropdown {
            visible: root.monitoringMode !== "push"
            width: parent.width
            label: "BACKGROUND POLLING"
            value: String(root.pollingInterval)
            options: [
              { value: "60", label: "Every minute" },
              { value: "120", label: "Every 2 minutes" },
              { value: "300", label: "Every 5 minutes" },
              { value: "600", label: "Every 10 minutes" },
              { value: "900", label: "Every 15 minutes" },
              { value: "1800", label: "Every 30 minutes" }
            ]
            foreground: root.foreground
            onChanged: function(value) {
              root.pollingInterval = Number(value)
              root.saveMonitoring()
            }
          }

          Dropdown {
            width: parent.width
            label: "ACTIVE ACTION POLLING"
            value: String(root.activePollingInterval)
            options: [
              { value: "5", label: "Every 5 seconds" },
              { value: "10", label: "Every 10 seconds" },
              { value: "15", label: "Every 15 seconds" },
              { value: "30", label: "Every 30 seconds" }
            ]
            foreground: root.foreground
            onChanged: function(value) {
              root.activePollingInterval = Number(value)
              root.saveMonitoring()
            }
          }

          Dropdown {
            visible: root.monitoringMode !== "interval"
            width: parent.width
            label: "PUSH DETECTION TIMEOUT"
            value: String(root.pushDetectionTimeout)
            options: [
              { value: "30", label: "30 seconds" },
              { value: "60", label: "1 minute" },
              { value: "90", label: "90 seconds" },
              { value: "120", label: "2 minutes" }
            ]
            foreground: root.foreground
            onChanged: function(value) {
              root.pushDetectionTimeout = Number(value)
              root.saveMonitoring()
            }
          }

          Text {
            visible: root.monitoringMode !== "interval"
            width: parent.width
            text: {
              var installed = root.hookStatus.installed || []
              var conflicts = root.hookStatus.conflicts || []
              var message = "Push detection enabled for " + installed.length + " local repositories."
              if (conflicts.length) message += " Existing hooks preserved for: " + conflicts.join(", ")
              return message
            }
            color: root.hookStatus.conflicts && root.hookStatus.conflicts.length ? root.urgent : Qt.darker(root.foreground, 1.3)
            font.family: Style.font.family
            font.pixelSize: Style.font.caption
            wrapMode: Text.WordWrap
          }
        }
      }
    }
  }
}
