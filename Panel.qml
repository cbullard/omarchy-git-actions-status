import QtQuick
import Quickshell
import Quickshell.Hyprland
import Quickshell.Io
import qs.Commons
import qs.Ui

Panel {
  id: root
  moduleName: "io.github.cbullard.github-actions"
  manageIpc: false

  property var anchorItem: null
  property var hostWidget: null

  readonly property string backend: localPath(Qt.resolvedUrl("backend"))
  readonly property string folderPickerHelper: localPath(Qt.resolvedUrl("FolderPicker.qml"))
  readonly property string launcherScript: localPath(Qt.resolvedUrl("gas"))
  readonly property string pluginManifest: localPath(Qt.resolvedUrl("manifest.json"))
  property string overallState: "idle"
  property string presentationState: "idle"
  property string lastFingerprint: ""
  property bool statusSeen: false
  property var runs: []
  property var selectedRepos: []
  property var pausedRepos: []
  property var acknowledgedFailures: ({})
  property var sources: []
  property var sourceStatuses: []
  property string projectRoot: ""
  property string errorText: ""
  property bool initialized: false
  property string currentTab: "status"
  property string focusSection: "tabs"
  property int tabCursorIndex: 0
  property int contentCursorIndex: -1
  property bool keyboardCursorActive: true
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
  property bool sourceEditorOpen: false
  property string editingSourceId: ""
  property string sourceTypeDraft: ""
  property string sourceNameDraft: ""
  property string sourceUrlDraft: ""
  property string sourceTokenDraft: ""
  property string sourceActionError: ""
  property string activeTestSourceId: ""
  property string lastTestSourceId: ""
  property string lastTestState: ""
  property string lastTestMessage: ""
  property bool deselectConfirmOpen: false
  property string pendingDeselectRepository: ""
  property bool removeSourceConfirmOpen: false
  property string pendingRemoveSourceId: ""
  property string pendingRemoveSourceName: ""
  property bool updateDialogOpen: false
  property bool reloadConfirmOpen: false
  property bool helpOpen: false
  property string launcherState: "not-installed"
  property string launcherMessage: ""
  property string pluginUpdateState: "unknown"
  property string loadedPluginVersion: ""
  property string installedPluginVersion: ""
  property string availablePluginVersion: ""
  property string localPluginCommit: ""
  property string pluginReleaseTag: ""
  property string pluginReleaseName: ""
  property string pluginReleaseURL: ""
  property var pluginReleaseNotes: []
  property string pluginReleasePublishedAt: ""
  property string pluginUpdateMessage: ""
  property string pluginUpdateCommandCopyState: "idle"
  property bool externalFocusTrackingReady: false
  property string externalFocusAddress: ""
  property int externalFocusWorkspaceId: -1

  readonly property color foreground: bar ? bar.foreground : Color.foreground
  readonly property color urgent: bar ? bar.urgent : Color.urgent
  readonly property color checkingColor: "#22d3ee"
  readonly property color runningColor: "#d29922"
  readonly property real foregroundLuminance: 0.2126 * foreground.r
    + 0.7152 * foreground.g + 0.0722 * foreground.b
  readonly property color successColor: foregroundLuminance > 0.5
    ? "#4ade80" : "#15803d"
  readonly property bool pluginReloadRequired: loadedPluginVersion !== ""
    && installedPluginVersion !== ""
    && loadedPluginVersion !== installedPluginVersion
  readonly property bool pluginUpdateAvailable: !pluginReloadRequired
    && pluginUpdateState === "available"
  readonly property bool pluginHeaderActionVisible: pluginReloadRequired
    || pluginUpdateAvailable
  readonly property string pluginUpdateCommand:
    "omarchy plugin update io.github.cbullard.github-actions"
  readonly property bool checkingActive: manualChecking
    || (pushDetectionActive && !pushRunDetected)
  readonly property color stateColor: checkingActive ? checkingColor
    : presentationState === "failure" ? urgent
    : presentationState === "success" ? successColor
    : presentationState === "running" ? runningColor
    : foreground
  readonly property string stateIcon: "󰊤"

  function captureExternalFocus() {
    externalFocusAddress = Hyprland.activeToplevel
      ? String(Hyprland.activeToplevel.address || "") : ""
    externalFocusWorkspaceId = Hyprland.focusedWorkspace
      ? Number(Hyprland.focusedWorkspace.id) : -1
  }

  function open() {
    captureExternalFocus()
    root.controller.show()
  }

  function close() {
    root.controller.hide()
  }

  function toggle() {
    if (opened) close()
    else open()
  }

  function dismissFromKeyboard() {
    if (reloadConfirmOpen) cancelPluginReload()
    else if (updateDialogOpen) closeUpdateDetails()
    else if (helpOpen) closeHelp()
    else if (deselectConfirmOpen) cancelDeselectRepository()
    else if (removeSourceConfirmOpen) cancelRemoveSource()
    else if (sourceEditorOpen) {
      if (!sourceActionProcess.running) cancelSourceEdit()
    }
    else close()
  }

  function openHelp() {
    pluginManifestFile.reload()
    helpOpen = true
    keyboardCursorActive = false
  }

  function closeHelp() {
    helpOpen = false
    keyboardCursorActive = true
    Qt.callLater(function() {
      if (root.opened) keyCatcher.forceActiveFocus()
    })
  }

  function toggleHelp() {
    if (helpOpen) closeHelp()
    else openHelp()
  }

  function updateLabel() {
    return availablePluginVersion !== ""
      ? "GAS v" + availablePluginVersion
      : "A newer GAS revision"
  }

  function updateURL() {
    return pluginReleaseURL !== ""
      ? pluginReleaseURL
      : "https://github.com/cbullard/omarchy-git-actions-status/releases"
  }

  function applyPluginManifest(value) {
    var version = String(value && value.version ? value.version : "").trim()
    if (version === "") return
    if (loadedPluginVersion === "") loadedPluginVersion = version
    installedPluginVersion = version
  }

  function requestPluginReload() {
    if (!pluginReloadRequired) return
    reloadConfirmOpen = true
    keyboardCursorActive = false
  }

  function cancelPluginReload() {
    reloadConfirmOpen = false
    keyboardCursorActive = !helpOpen
    Qt.callLater(function() {
      if (root.opened && !root.helpOpen) keyCatcher.forceActiveFocus()
    })
  }

  function confirmPluginReload() {
    reloadConfirmOpen = false
    pluginUpdateMessage = ""
    // This command stops the shell that owns this panel. Launch it detached so
    // destroying the panel cannot terminate the restart before it relaunches.
    Quickshell.execDetached(["omarchy", "restart", "shell"])
  }

  function showUpdateDetails() {
    if (helpOpen) closeHelp()
    updateDialog.selectedIndex = 1
    updateDialogOpen = true
    keyboardCursorActive = false
  }

  function closeUpdateDetails() {
    updateDialogOpen = false
    pluginUpdateCommandCopyState = "idle"
    pluginUpdateCommandCopyTimer.stop()
    keyboardCursorActive = true
    Qt.callLater(function() {
      if (root.opened) keyCatcher.forceActiveFocus()
    })
  }

  function copyPluginUpdateCommand() {
    if (pluginUpdateCopyProcess.running) return
    pluginUpdateCommandCopyState = "copying"
    pluginUpdateCopyProcess.command = ["wl-copy", pluginUpdateCommand]
    pluginUpdateCopyProcess.running = true
  }

  function switchPanel(direction) {
    if (root.bar && typeof root.bar.switchPanelFrom === "function")
      return root.bar.switchPanelFrom(root.hostWidget || root, direction)
    return false
  }

  function loadConfig() {
    if (!configProcess.running) configProcess.running = true
  }

  function loadSources() {
    if (!sourceListProcess.running) sourceListProcess.running = true
  }

  function applyConfig(value) {
    selectedRepos = value.selected || []
    pausedRepos = value.paused || []
    sources = value.sources || []
    projectRoot = value.roots && value.roots.length ? value.roots[0] : ""
    monitoringMode = value.monitoringMode || "hybrid"
    pollingInterval = Number(value.pollingInterval || 120)
    activePollingInterval = Number(value.activePollingInterval || 15)
    pushDetectionTimeout = Number(value.pushDetectionTimeout || 90)
    triggerPath = value.triggerPath || ""
    hookStatus = value.hooks || ({ "installed": [], "conflicts": [] })
    initialized = true
  }

  function sourceForId(sourceId) {
    for (var i = 0; i < sources.length; i++)
      if (String(sources[i].id || "") === sourceId) return sources[i]
    return null
  }

  function sourceStatusForId(sourceId) {
    for (var i = 0; i < sourceStatuses.length; i++)
      if (String(sourceStatuses[i].id || "") === sourceId) return sourceStatuses[i]
    return null
  }

  function sourceSummary(source) {
    var sourceId = String(source.id || "")
    if (activeTestSourceId === sourceId) return "Testing connection…"
    if (lastTestSourceId === sourceId && lastTestState !== "") return lastTestMessage
    var status = sourceStatusForId(sourceId)
    if (!status) return "Checking connection…"
    if (status.state === "connected")
      return "Connected" + (status.user ? " as " + status.user : "")
    return status.error || "Unavailable"
  }

  function sourceConnectionDetail(source) {
    if (source.type === "github") {
      if (source.authMode === "token") return "Uses an access token stored in the desktop keyring."
      return "Automatically uses your existing gh login."
    }
    return String(source.baseUrl || (source.type === "gitlab" ? "GitLab"
      : source.type === "gitea" ? "Gitea" : "Forgejo"))
  }

  function sourceDisplayName(source) {
    if (source.type === "github" && source.authMode !== "token") return "GitHub CLI"
    return String(source.name || "Connection")
  }

  function sourceIsEditable(source) {
    return source.type === "forgejo" || source.type === "gitea" || source.type === "gitlab"
      || (source.type === "github" && source.authMode === "token")
  }

  function sourceSummaryColor(source) {
    var sourceId = String(source.id || "")
    if (activeTestSourceId === sourceId) return checkingColor
    if (lastTestSourceId === sourceId)
      return lastTestState === "success" ? successColor : urgent
    var status = sourceStatusForId(sourceId)
    return !status ? Qt.darker(foreground, 1.3)
      : status.state === "connected" ? successColor : urgent
  }

  function sourceTestButtonLabel(sourceId) {
    sourceId = String(sourceId || "")
    if (activeTestSourceId === sourceId) return "Testing…"
    if (lastTestSourceId === sourceId)
      return lastTestState === "success" ? "Passed" : "Failed"
    return "Test"
  }

  function beginSourceTest(sourceId) {
    sourceTestResultTimer.stop()
    activeTestSourceId = String(sourceId || "")
    lastTestSourceId = ""
    lastTestState = ""
    lastTestMessage = ""
  }

  function finishSourceTest(sourceId, succeeded, message) {
    activeTestSourceId = ""
    lastTestSourceId = String(sourceId || "")
    lastTestState = succeeded ? "success" : "error"
    lastTestMessage = String(message || (succeeded ? "Connection test passed" : "Connection test failed"))
    sourceTestResultTimer.restart()
  }

  function clearSourceTestResult() {
    lastTestSourceId = ""
    lastTestState = ""
    lastTestMessage = ""
  }

  function selectedSourceCount() {
    var seen = ({})
    var count = 0
    for (var i = 0; i < selectedRepos.length; i++) {
      var value = String(selectedRepos[i] || "")
      if (isRepositoryPaused(value)) continue
      var separator = value.indexOf(":")
      var sourceId = separator >= 0 ? value.slice(0, separator) : "github"
      if (!seen[sourceId]) {
        seen[sourceId] = true
        count++
      }
    }
    return count
  }

  function isRepositoryPaused(repositoryId) {
    return pausedRepos.indexOf(String(repositoryId || "")) >= 0
  }

  function activeRepositoryCount() {
    var count = 0
    for (var i = 0; i < selectedRepos.length; i++)
      if (!isRepositoryPaused(selectedRepos[i])) count++
    return count
  }

  function selectTab(index) {
    var tabs = ["status", "repos", "setup"]
    if (index < 0 || index >= tabs.length) return
    if (sourceEditorOpen) return
    tabCursorIndex = index
    currentTab = tabs[index]
    focusSection = "tabs"
    contentCursorIndex = -1
    panelScroll.contentY = 0
  }

  function moveTab(direction) {
    selectTab((tabCursorIndex + (direction < 0 ? -1 : 1) + 3) % 3)
  }

  function appendKeyboardTarget(targets, item) {
    if (item && item.visible && item.enabled !== false) targets.push(item)
  }

  function keyboardTargets() {
    var targets = []
    var i
    if (currentTab === "status") {
      for (i = 0; i < runRepeater.count; i++) appendKeyboardTarget(targets, runRepeater.itemAt(i))
    } else if (currentTab === "repos") {
      appendKeyboardTarget(targets, repoPicker)
      for (i = 0; i < selectedRepoRepeater.count; i++) {
        var repositoryRow = selectedRepoRepeater.itemAt(i)
        if (!repositoryRow || typeof repositoryRow.keyboardTargets !== "function") continue
        var repositoryTargets = repositoryRow.keyboardTargets()
        for (var repositoryIndex = 0; repositoryIndex < repositoryTargets.length; repositoryIndex++)
          appendKeyboardTarget(targets, repositoryTargets[repositoryIndex])
      }
    } else if (currentTab === "setup") {
      if (sourceEditorOpen) {
        appendKeyboardTarget(targets, connectionTypeDropdown)
        if (sourceTypeDraft !== "") {
          appendKeyboardTarget(targets, sourceNameField)
          appendKeyboardTarget(targets, sourceUrlField)
          appendKeyboardTarget(targets, sourceTokenField)
        }
        appendKeyboardTarget(targets, cancelSourceButton)
        appendKeyboardTarget(targets, saveSourceButton)
      } else {
        if (pluginUpdateAvailable) appendKeyboardTarget(targets, viewUpdateButton)
        appendKeyboardTarget(targets, launcherButton)
        appendKeyboardTarget(targets, rootField)
        appendKeyboardTarget(targets, browseButton)
        appendKeyboardTarget(targets, modeDropdown)
        appendKeyboardTarget(targets, backgroundDropdown)
        appendKeyboardTarget(targets, activeDropdown)
        appendKeyboardTarget(targets, timeoutDropdown)
        appendKeyboardTarget(targets, addConnectionButton)
        for (i = 0; i < sourceRepeater.count; i++) {
          var row = sourceRepeater.itemAt(i)
          if (!row || typeof row.keyboardTargets !== "function") continue
          var rowTargets = row.keyboardTargets()
          for (var j = 0; j < rowTargets.length; j++) appendKeyboardTarget(targets, rowTargets[j])
        }
      }
    }
    return targets
  }

  function currentContentTarget() {
    var targets = keyboardTargets()
    if (contentCursorIndex < 0 || contentCursorIndex >= targets.length) return null
    return targets[contentCursorIndex]
  }

  function targetHasCursor(item) {
    return keyboardCursorActive && focusSection === "content" && currentContentTarget() === item
  }

  function ensureTargetVisible(target) {
    if (!target) return
    if (sourceEditorOpen) {
      var editorPoint = target.mapToItem(connectionEditorContent, 0, 0)
      var editorMargin = Style.spacing.md
      var editorTop = editorPoint.y
      var editorBottom = editorTop + target.height
      if (editorTop < connectionEditorScroll.contentY + editorMargin)
        connectionEditorScroll.contentY = Math.max(0, editorTop - editorMargin)
      else if (editorBottom > connectionEditorScroll.contentY + connectionEditorScroll.height - editorMargin)
        connectionEditorScroll.contentY = Math.min(
          Math.max(0, connectionEditorScroll.contentHeight - connectionEditorScroll.height),
          editorBottom - connectionEditorScroll.height + editorMargin)
      return
    }
    var point = target.mapToItem(content, 0, 0)
    var margin = Style.spacing.md
    var top = point.y
    var bottom = top + target.height
    if (top < panelScroll.contentY + margin)
      panelScroll.contentY = Math.max(0, top - margin)
    else if (bottom > panelScroll.contentY + panelScroll.height - margin)
      panelScroll.contentY = Math.min(panelScroll.contentHeight - panelScroll.height, bottom - panelScroll.height + margin)
  }

  function enterTabContent() {
    var targets = keyboardTargets()
    if (targets.length === 0) return
    focusSection = "content"
    contentCursorIndex = 0
    ensureTargetVisible(targets[0])
  }

  function moveKeyboardCursor(dx, dy) {
    keyboardCursorActive = true
    if (focusSection === "tabs") {
      if (dx !== 0) moveTab(dx)
      else if (dy > 0) enterTabContent()
      return
    }
    var targets = keyboardTargets()
    if (targets.length === 0) {
      focusSection = "tabs"
      contentCursorIndex = -1
      return
    }
    if (sourceEditorOpen && dx !== 0) {
      var current = currentContentTarget()
      if (current === cancelSourceButton && dx > 0)
        contentCursorIndex = targets.indexOf(saveSourceButton)
      else if (current === saveSourceButton && dx < 0)
        contentCursorIndex = targets.indexOf(cancelSourceButton)
      if (contentCursorIndex >= 0) ensureTargetVisible(targets[contentCursorIndex])
      return
    }
    if (dy === 0) return
    if (sourceEditorOpen) {
      if (contentCursorIndex < 0 || contentCursorIndex >= targets.length)
        contentCursorIndex = dy < 0 ? targets.length - 1 : 0
      else
        contentCursorIndex = (contentCursorIndex + (dy < 0 ? -1 : 1) + targets.length) % targets.length
      ensureTargetVisible(targets[contentCursorIndex])
      return
    }
    if (dy < 0 && contentCursorIndex <= 0) {
      focusSection = "tabs"
      contentCursorIndex = -1
      panelScroll.contentY = 0
      return
    }
    contentCursorIndex = Math.max(0, Math.min(targets.length - 1, contentCursorIndex + (dy < 0 ? -1 : 1)))
    ensureTargetVisible(targets[contentCursorIndex])
  }

  function activateKeyboardCursor() {
    if (focusSection !== "content") return
    var target = currentContentTarget()
    if (!target) return
    if (typeof target.open === "function") target.open()
    else if (typeof target.clicked === "function") target.clicked()
    else if (typeof target.forceActiveFocus === "function") target.forceActiveFocus()
  }

  function activeTextField() {
    if (sourceNameField.activeFocus) return sourceNameField
    if (sourceUrlField.activeFocus) return sourceUrlField
    if (sourceTokenField.activeFocus) return sourceTokenField
    if (rootField.activeFocus) return rootField
    return null
  }

  function focusTextFieldTarget(field, selectContents) {
    var targets = keyboardTargets()
    var index = targets.indexOf(field)
    if (index < 0) return
    keyboardCursorActive = true
    focusSection = "content"
    contentCursorIndex = index
    ensureTargetVisible(field)
    if (selectContents) field.selectAll()
    field.forceActiveFocus()
  }

  function moveFromTextField(field, direction) {
    var targets = keyboardTargets()
    var index = targets.indexOf(field)
    if (index < 0) return
    var nextIndex = Math.max(0, Math.min(targets.length - 1, index + direction))
    keyboardCursorActive = true
    focusSection = "content"
    contentCursorIndex = nextIndex
    var target = targets[nextIndex]
    ensureTargetVisible(target)
    if (target === rootField || target === sourceNameField
        || target === sourceUrlField || target === sourceTokenField)
      target.forceActiveFocus()
    else
      keyCatcher.forceActiveFocus()
  }

  function handleTextFieldNavigation(event, field) {
    if (event.key === Qt.Key_Up) {
      moveFromTextField(field, -1)
      event.accepted = true
    } else if (event.key === Qt.Key_Down || event.key === Qt.Key_Return || event.key === Qt.Key_Enter) {
      moveFromTextField(field, 1)
      event.accepted = true
    } else if (event.key === Qt.Key_Tab || event.key === Qt.Key_Backtab) {
      moveFromTextField(field,
        (event.modifiers & Qt.ShiftModifier) || event.key === Qt.Key_Backtab ? -1 : 1)
      event.accepted = true
    }
  }

  function checkLauncher() {
    if (launcherProcess.running) return
    launcherProcess.actionKind = "status"
    launcherProcess.command = [launcherScript, "launcher-status"]
    launcherProcess.running = true
  }

  function checkForPluginUpdate(force) {
    if (pluginUpdateProcess.running) return
    force = force === true
    if (force) pluginUpdateMessage = ""
    pluginUpdateProcess.manualRequest = force
    pluginUpdateProcess.command = force
      ? [backend, "update-status", "--force"]
      : [backend, "update-status"]
    pluginUpdateProcess.running = true
  }

  function manuallyCheckForPluginUpdate() {
    checkForPluginUpdate(true)
  }

  function toggleLauncher() {
    if (launcherProcess.running) return
    launcherMessage = ""
    launcherProcess.actionKind = launcherState === "installed" ? "remove" : "install"
    launcherProcess.command = [launcherScript,
      launcherState === "installed" ? "uninstall-launcher" : "install-launcher"]
    launcherProcess.running = true
  }

  function keyboardInputBlocked() {
    return reloadConfirmOpen
      || updateDialogOpen
      || helpOpen
      || deselectConfirmOpen
      || removeSourceConfirmOpen
      || repoPicker.popupOpen
      || sourceNameField.activeFocus
      || sourceUrlField.activeFocus
      || sourceTokenField.activeFocus
      || rootField.activeFocus
      || connectionTypeDropdown.popupOpen
      || modeDropdown.popupOpen
      || backgroundDropdown.popupOpen
      || activeDropdown.popupOpen
      || timeoutDropdown.popupOpen
  }

  function selectedRepositoryLabel(repositoryId) {
    var value = String(repositoryId || "")
    var separator = value.indexOf(":")
    var sourceId = separator >= 0 ? value.slice(0, separator) : "github"
    var repository = separator >= 0 ? value.slice(separator + 1) : value
    var source = sourceForId(sourceId)
    var sourceName = source ? String(source.name || sourceId) : sourceId
    return sourceName + "  ·  " + repository
  }

  function deselectRepository(repositoryId) {
    if (selectionProcess.running) return
    var remaining = []
    for (var i = 0; i < selectedRepos.length; i++)
      if (String(selectedRepos[i]) !== String(repositoryId)) remaining.push(selectedRepos[i])
    saveSelections(remaining)
  }

  function requestDeselectRepository(repositoryId) {
    if (selectionProcess.running) return
    pendingDeselectRepository = String(repositoryId || "")
    deselectConfirmOpen = pendingDeselectRepository !== ""
  }

  function cancelDeselectRepository() {
    deselectConfirmOpen = false
    pendingDeselectRepository = ""
  }

  function confirmDeselectRepository() {
    var repositoryId = pendingDeselectRepository
    cancelDeselectRepository()
    if (repositoryId !== "") deselectRepository(repositoryId)
  }

  function beginAddSource(sourceType) {
    editingSourceId = ""
    sourceTypeDraft = sourceType || ""
    sourceNameDraft = ""
    sourceUrlDraft = ""
    sourceTokenDraft = ""
    sourceActionError = ""
    sourceEditorOpen = true
    connectionEditorScroll.contentY = 0
    Qt.callLater(function() {
      var targets = root.keyboardTargets()
      root.keyboardCursorActive = true
      root.focusSection = "content"
      root.contentCursorIndex = targets.indexOf(connectionTypeDropdown)
      root.ensureTargetVisible(connectionTypeDropdown)
      keyCatcher.forceActiveFocus()
    })
  }

  function beginEditSource(source) {
    editingSourceId = String(source.id || "")
    sourceTypeDraft = source.type === "github" ? "github-token" : String(source.type || "forgejo")
    sourceNameDraft = String(source.name || "")
    sourceUrlDraft = String(source.baseUrl || "")
    sourceTokenDraft = ""
    sourceActionError = ""
    sourceEditorOpen = true
    connectionEditorScroll.contentY = 0
    Qt.callLater(function() { root.focusTextFieldTarget(sourceNameField, true) })
  }

  function toggleSourceEdit(source) {
    var sourceId = String(source.id || "")
    if (sourceEditorOpen && editingSourceId === sourceId) cancelSourceEdit()
    else beginEditSource(source)
  }

  function cancelSourceEdit() {
    sourceEditorOpen = false
    editingSourceId = ""
    sourceTypeDraft = ""
    sourceTokenDraft = ""
    sourceActionError = ""
    Qt.callLater(function() {
      if (!root.opened) return
      var targets = root.keyboardTargets()
      root.focusSection = "content"
      root.contentCursorIndex = Math.max(0, targets.indexOf(addConnectionButton))
      root.ensureTargetVisible(root.currentContentTarget())
      keyCatcher.forceActiveFocus()
    })
  }

  function saveSource() {
    if (sourceActionProcess.running) return
    sourceActionError = ""
    sourceActionProcess.actionKind = "save"
    sourceActionProcess.targetSourceId = editingSourceId
    sourceActionProcess.responseError = ""
    sourceActionProcess.responseState = ""
    sourceActionProcess.responseUser = ""
    sourceActionProcess.secret = sourceTokenDraft
    if (sourceTypeDraft === "github-token")
      sourceActionProcess.command = [backend, "save-github-source", editingSourceId,
        sourceNameDraft.trim()]
    else if (sourceTypeDraft === "gitea")
      sourceActionProcess.command = [backend, "save-gitea-source", editingSourceId,
        sourceNameDraft.trim(), sourceUrlDraft.trim()]
    else if (sourceTypeDraft === "gitlab")
      sourceActionProcess.command = [backend, "save-gitlab-source", editingSourceId,
        sourceNameDraft.trim(), sourceUrlDraft.trim()]
    else
      sourceActionProcess.command = [backend, "save-source", editingSourceId,
        sourceNameDraft.trim(), sourceUrlDraft.trim()]
    sourceActionProcess.running = true
  }

  function testSource(sourceId) {
    if (sourceActionProcess.running) return
    sourceActionError = ""
    beginSourceTest(sourceId)
    sourceActionProcess.actionKind = "test"
    sourceActionProcess.targetSourceId = sourceId
    sourceActionProcess.responseError = ""
    sourceActionProcess.responseState = ""
    sourceActionProcess.responseUser = ""
    sourceActionProcess.command = [backend, "test-source", sourceId]
    sourceActionProcess.running = true
  }

  function removeSource(sourceId) {
    if (sourceActionProcess.running) return
    sourceActionError = ""
    sourceActionProcess.actionKind = "remove"
    sourceActionProcess.targetSourceId = sourceId
    sourceActionProcess.responseError = ""
    sourceActionProcess.responseState = ""
    sourceActionProcess.responseUser = ""
    sourceActionProcess.command = [backend, "remove-source", sourceId]
    sourceActionProcess.running = true
  }

  function requestRemoveSource(source) {
    if (sourceActionProcess.running) return
    pendingRemoveSourceId = String(source.id || "")
    pendingRemoveSourceName = String(source.name || "connection")
    removeSourceConfirmOpen = pendingRemoveSourceId !== ""
  }

  function cancelRemoveSource() {
    removeSourceConfirmOpen = false
    pendingRemoveSourceId = ""
    pendingRemoveSourceName = ""
  }

  function confirmRemoveSource() {
    var sourceId = pendingRemoveSourceId
    cancelRemoveSource()
    if (sourceId !== "") removeSource(sourceId)
  }

  function insecureRemoteSource() {
    var value = sourceUrlDraft.trim().toLowerCase()
    if (value.indexOf("http://") !== 0) return false
    var host = value.slice(7).split("/")[0].split(":")[0]
    return host !== "localhost" && host !== "127.0.0.1" && host !== "[::1]"
      && host.slice(-10) !== ".localhost"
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
      parts.push(String(items[i].repoId || items[i].repo || "") + ":" + String(items[i].id || "") + ":" + String(items[i].state || ""))
    return parts.join("|")
  }

  function isFailureState(state) {
    return state === "failure" || state === "cancelled" || state === "timed_out"
      || state === "action_required" || state === "startup_failure" || state === "error"
  }

  function failureKey(run) {
    return String(run.repoId || run.repo || "") + ":" + String(run.id || "")
      + ":" + String(run.state || "")
  }

  function acknowledgeFailures(items) {
    var acknowledged = Object.assign({}, acknowledgedFailures)
    for (var i = 0; i < items.length; i++)
      if (isFailureState(items[i].state)) acknowledged[failureKey(items[i])] = true
    acknowledgedFailures = acknowledged
  }

  function hasUnacknowledgedFailure(items) {
    for (var i = 0; i < items.length; i++)
      if (isFailureState(items[i].state) && !acknowledgedFailures[failureKey(items[i])]) return true
    return false
  }

  function acknowledgeStatus() {
    if (overallState === "failure") acknowledgeFailures(runs)
    if (presentationState === "success" || presentationState === "failure") {
      presentationState = "idle"
      successDisplayTimer.stop()
    }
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
      if (root.opened) acknowledgeFailures(nextRuns)
      presentationState = hasUnacknowledgedFailure(nextRuns) ? "failure" : "idle"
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
      if (String(items[i].repoId || items[i].repo || "") === repository) return items[i]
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
    if (repository === "" || selectedRepos.indexOf(repository) < 0
        || isRepositoryPaused(repository)) return
    var current = runForRepository(runs, repository)
    pushRepository = repository
    pushBaselineId = current ? String(current.id || "") : ""
    pushDeadline = Date.now() + pushDetectionTimeout * 1000
    pushRunDetected = false
    pushDetectionActive = true
    pushPollTimer.restart()
  }

  function normalPollingInterval() {
    if (activeRepositoryCount() === 0) return 0
    if (overallState === "running") return activePollingInterval * 1000
    if (monitoringMode === "interval" || monitoringMode === "hybrid")
      return pollingInterval * 1000
    return 0
  }

  function saveRoot(path) {
    var clean = String(path || "").trim()
    projectRoot = clean
    rootProcess.command = [backend, "set-root", clean]
    rootProcess.running = true
  }

  function openFolderPicker() {
    if (folderPickerProcess.running) return
    errorText = ""
    folderPickerProcess.selectedFolder = ""
    folderPickerProcess.command = ["qml6", folderPickerHelper]
    folderPickerProcess.running = true
  }

  function localPath(url) {
    return decodeURIComponent(String(url || "").replace(/^file:\/\//, ""))
  }

  function saveSelections(values) {
    selectedRepos = values
    selectionProcess.command = [backend, "set-selections", JSON.stringify(values)]
    selectionProcess.running = true
  }

  function toggleRepositoryPause(repositoryId) {
    if (pauseProcess.running) return
    var repository = String(repositoryId || "")
    if (repository === "") return
    var updated = []
    var paused = isRepositoryPaused(repository)
    for (var i = 0; i < pausedRepos.length; i++) {
      var existing = String(pausedRepos[i] || "")
      if (existing !== repository) updated.push(existing)
    }
    if (!paused) updated.push(repository)
    pausedRepos = updated
    if (!paused && pushRepository === repository) stopPushDetection()
    pauseProcess.command = [backend, "set-paused", JSON.stringify(updated)]
    pauseProcess.running = true
  }

  function addRepositorySelection(values) {
    if (!values || typeof values.length !== "number" || values.length === 0) return
    var repository = String(values[values.length - 1] || "")
    repoPicker.values = []
    repoPicker.close()
    if (repository === "") return

    var updated = []
    var alreadySelected = false
    for (var i = 0; i < selectedRepos.length; i++) {
      var existing = String(selectedRepos[i] || "")
      updated.push(existing)
      if (existing === repository) alreadySelected = true
    }
    if (alreadySelected) return
    updated.push(repository)
    saveSelections(updated)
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
    if (run.state === "running" || run.state === "none" || !run.updatedAt) return label

    var completedAt = new Date(run.updatedAt)
    if (isNaN(completedAt.getTime())) return label
    return label + ": " + Qt.formatDateTime(completedAt, "MMM d, yyyy h:mm AP")
  }

  function statusIcon(state) {
    if (state === "success") return "✓"
    if (state === "running") return "⟳"
    if (state === "none" || state === "idle") return "○"
    if (state === "cancelled") return "–"
    if (state === "timed_out" || state === "error") return "!"
    return "✕"
  }

  function providerIcon(run) {
    var source = sourceForId(String(run.sourceId || ""))
    var provider = source ? String(source.type || "") : "github"
    if (provider === "github") return "\uf09b"
    if (provider === "gitlab") return "\uf296"
    if (provider === "forgejo") return "\uf335"
    if (provider === "gitea") return "\uf339"
    return "\uf1d3"
  }

  function recentActionStatusLabel(run) {
    return statusIcon(run.state) + "  " + statusLabel(run)
  }

  function recentActionTooltip(run) {
    var details = [String(run.repo || "")]
    if (run.branch) details.push("Branch: " + run.branch)
    if (run.workflow) details.push("Workflow: " + run.workflow)
    details.push("Source: " + (run.sourceName || "GitHub"))
    var source = sourceForId(String(run.sourceId || ""))
    if (source && source.baseUrl) details.push("Instance: " + source.baseUrl)
    return details.join("\n")
  }

  function runColor(state) {
    if (state === "running") return runningColor
    if (state === "success") return successColor
    if (state === "none") return Qt.darker(foreground, 1.6)
    return urgent
  }

  Component.onCompleted: {
    pluginManifestFile.reload()
    loadConfig()
    checkLauncher()
    checkForPluginUpdate()
  }
  onOpenedChanged: if (opened) {
    pluginManifestFile.reload()
    acknowledgeStatus()
    externalFocusTrackingReady = false
    externalFocusArmTimer.restart()
    keyboardCursorActive = true
    selectTab(0)
    Qt.callLater(function() {
      if (root.opened) keyCatcher.forceActiveFocus()
    })
    refresh()
  } else {
    externalFocusArmTimer.stop()
    externalFocusTrackingReady = false
    updateDialogOpen = false
    reloadConfirmOpen = false
    helpOpen = false
    cancelDeselectRepository()
    cancelRemoveSource()
    // Keep an unfinished connection draft when GAS hides because focus moved
    // elsewhere. Cancel, the editor close button, and a successful save still
    // clear it explicitly.
  }

  Timer {
    id: externalFocusArmTimer
    interval: 250
    repeat: false
    onTriggered: root.externalFocusTrackingReady = true
  }

  Connections {
    target: Hyprland

    function onActiveToplevelChanged() {
      if (!root.opened || !root.externalFocusTrackingReady) return
      var address = Hyprland.activeToplevel
        ? String(Hyprland.activeToplevel.address || "") : ""
      if (address !== root.externalFocusAddress) root.close()
    }

    function onFocusedWorkspaceChanged() {
      if (!root.opened || !root.externalFocusTrackingReady) return
      var workspaceId = Hyprland.focusedWorkspace
        ? Number(Hyprland.focusedWorkspace.id) : -1
      if (workspaceId !== root.externalFocusWorkspaceId) root.close()
    }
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

  Timer {
    id: sourceTestResultTimer
    interval: 5000
    repeat: false
    onTriggered: root.clearSourceTestResult()
  }

  Timer {
    id: pluginUpdateCommandCopyTimer
    interval: 2500
    repeat: false
    onTriggered: root.pluginUpdateCommandCopyState = "idle"
  }

  Timer {
    interval: 86400000
    running: true
    repeat: true
    onTriggered: root.checkForPluginUpdate()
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
    onExited: function(code) {
      if (code === 0) {
        root.loadSources()
        root.refresh()
      }
    }
  }

  Process {
    id: sourceListProcess
    command: [root.backend, "sources"]
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: {
        try {
          var value = JSON.parse(text)
          if (value.error) root.sourceActionError = value.error
          else root.sourceStatuses = value
        } catch (error) {
          root.sourceActionError = "Could not read connections"
        }
      }
    }
  }

  Process {
    id: sourceActionProcess
    property string actionKind: ""
    property string targetSourceId: ""
    property string secret: ""
    property string responseError: ""
    property string responseState: ""
    property string responseUser: ""
    command: []
    stdinEnabled: true
    onStarted: {
      if (actionKind === "save") write(secret + "\n")
      secret = ""
      root.sourceTokenDraft = ""
    }
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: {
        sourceActionProcess.responseError = ""
        sourceActionProcess.responseState = ""
        sourceActionProcess.responseUser = ""
        try {
          var value = JSON.parse(text)
          if (value.error) sourceActionProcess.responseError = value.error
          sourceActionProcess.responseState = String(value.state || "")
          sourceActionProcess.responseUser = String(value.user || "")
        } catch (error) { }
      }
    }
    onExited: function(code) {
      var completedAction = actionKind
      var completedSourceId = targetSourceId

      if (completedAction === "test") {
        var succeeded = code === 0 && responseError === "" && responseState === "connected"
        var message = responseError
        if (succeeded)
          message = "Connected" + (responseUser !== "" ? " as " + responseUser : "") + " · Test passed"
        else if (message === "")
          message = code === 0 ? "Could not read connection test result" : "Connection test failed"
        root.finishSourceTest(completedSourceId, succeeded, message)
        actionKind = ""
        targetSourceId = ""
        root.loadSources()
        return
      }

      if (code !== 0) {
        root.sourceActionError = responseError || "Connection action failed"
        actionKind = ""
        targetSourceId = ""
        return
      }
      if (completedAction === "save" || completedAction === "remove") root.cancelSourceEdit()
      actionKind = ""
      targetSourceId = ""
      root.loadConfig()
      root.loadSources()
      repoPicker.refresh()
    }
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
          root.errorText = "Could not read Git Actions status"
        }
      }
    }
    stderr: StdioCollector { id: statusError; waitForEnd: true }
    onExited: function(code) {
      root.manualChecking = false
      if (code !== 0 && root.errorText === "")
        root.errorText = String(statusError.text || "Source query failed").trim()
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
    id: pluginManifestFile
    path: root.pluginManifest
    watchChanges: true
    printErrors: false
    onLoaded: {
      try { root.applyPluginManifest(JSON.parse(text())) }
      catch (error) { }
    }
    onFileChanged: reload()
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
    id: pauseProcess
    command: []
    onExited: function(code) {
      if (code === 0) {
        root.loadConfig()
        root.refresh()
      } else {
        root.errorText = "Could not update repository pause state"
        root.loadConfig()
      }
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

  Process {
    id: folderPickerProcess

    property string selectedFolder: ""
    command: []

    function readSelection(output) {
      var marker = "GAS_FOLDER_SELECTED="
      var value = String(output || "")
      var start = value.lastIndexOf(marker)
      if (start < 0) return
      start += marker.length
      var end = value.indexOf("\n", start)
      selectedFolder = value.slice(start, end < 0 ? value.length : end).trim()
    }

    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: folderPickerProcess.readSelection(text)
    }
    stderr: StdioCollector {
      waitForEnd: true
      onStreamFinished: folderPickerProcess.readSelection(text)
    }
    onExited: function(code) {
      if (selectedFolder !== "")
        root.saveRoot(root.localPath(selectedFolder))
      else if (code !== 0)
        root.errorText = "Could not open the project folder picker"
    }
  }

  Process {
    id: pluginUpdateProcess
    property bool manualRequest: false
    command: []
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: {
        try {
          var value = JSON.parse(text)
          root.pluginUpdateState = String(value.state || "unknown")
          if (root.installedPluginVersion === "")
            root.applyPluginManifest({ "version": String(value.installedVersion || "") })
          root.availablePluginVersion = String(value.availableVersion || "")
          root.localPluginCommit = String(value.localCommit || "")
          root.pluginReleaseTag = String(value.releaseTag || "")
          root.pluginReleaseName = String(value.releaseName || "")
          root.pluginReleaseURL = String(value.releaseUrl || "")
          root.pluginReleaseNotes = value.releaseNotes instanceof Array
            ? value.releaseNotes : []
          root.pluginReleasePublishedAt = String(value.publishedAt || "")
          if (pluginUpdateProcess.manualRequest) {
            if (root.pluginUpdateState === "available") {
              root.pluginUpdateMessage = ""
              Qt.callLater(root.showUpdateDetails)
            } else if (root.pluginUpdateState === "current") {
              root.pluginUpdateMessage = "You're up to date."
            } else if (root.pluginUpdateState === "development") {
              root.pluginUpdateMessage = "Update checks are disabled for development copies."
            } else if (root.pluginUpdateState === "no-releases") {
              root.pluginUpdateMessage = "No published GAS releases found yet."
            } else {
              root.pluginUpdateMessage = "Couldn't check for updates. Try again later."
            }
          }
        } catch (error) {
          root.pluginUpdateState = "unknown"
          root.pluginReleaseNotes = []
          if (pluginUpdateProcess.manualRequest)
            root.pluginUpdateMessage = "Couldn't check for updates. Try again later."
        }
      }
    }
    onExited: function(code) {
      if (manualRequest && code !== 0)
        root.pluginUpdateMessage = "Couldn't check for updates. Try again later."
      manualRequest = false
    }
  }

  Process {
    id: pluginUpdateCopyProcess
    command: []
    onExited: function(code) {
      if (!root.updateDialogOpen) {
        root.pluginUpdateCommandCopyState = "idle"
        return
      }
      root.pluginUpdateCommandCopyState = code === 0 ? "copied" : "failed"
      pluginUpdateCommandCopyTimer.restart()
    }
  }

  Process {
    id: launcherProcess
    property string actionKind: ""
    command: []
    stdout: StdioCollector { id: launcherOutput; waitForEnd: true }
    stderr: StdioCollector { id: launcherError; waitForEnd: true }
    onExited: function(code) {
      if (actionKind === "status") {
        if (code === 0) {
          var value = String(launcherOutput.text || "").trim()
          root.launcherState = value === "installed" || value === "outdated"
            ? value : "not-installed"
        } else {
          root.launcherState = "not-installed"
          root.launcherMessage = String(launcherError.text || "Could not check launcher status").trim()
        }
        actionKind = ""
        return
      }

      if (code === 0) {
        root.launcherMessage = actionKind === "remove"
          ? "Launcher removed." : "Launcher installed. Search for GAS with Super+Space."
        actionKind = ""
        Qt.callLater(root.checkLauncher)
      } else {
        root.launcherMessage = String(launcherError.text || "Could not update launcher").trim()
        actionKind = ""
      }
    }
  }

  KeyboardPanel {
    id: panel
    anchorItem: root.anchorItem
    owner: root.hostWidget || root
    bar: root.bar
    open: root.opened
    focusTarget: keyCatcher
    contentWidth: panel.fittedContentWidth(Style.space(420))
    contentHeight: root.updateDialogOpen
      ? panel.fittedContentHeight(updateDialogCard.naturalHeight + Style.space(24))
      : root.helpOpen
      ? panel.fittedContentHeight(helpCard.naturalHeight + Style.space(24))
      : root.currentTab === "setup"
      ? panel.cappedContentHeight(panel.screenH > 0 ? panel.screenH * 0.8 : Style.space(720))
      : panel.fittedContentHeight(content.implicitHeight + Style.space(24), Style.space(720))

    Item {
      id: keyCatcher
      anchors.fill: parent
      focus: true
      Keys.priority: Keys.BeforeItem
      Keys.onPressed: function(event) {
        if (root.reloadConfirmOpen) {
          if (reloadConfirm.handleKey(event)) event.accepted = true
          return
        }
        if (root.updateDialogOpen) {
          if (updateDialog.handleKey(event)) event.accepted = true
          return
        }
        if (root.deselectConfirmOpen) {
          if (deselectConfirm.handleKey(event)) event.accepted = true
          return
        }
        if (root.removeSourceConfirmOpen) {
          if (removeSourceConfirm.handleKey(event)) event.accepted = true
          return
        }
        if (event.key === Qt.Key_Escape) {
          var focusedField = root.activeTextField()
          if (focusedField) {
            root.focusTextFieldTarget(focusedField, false)
            keyCatcher.forceActiveFocus()
          } else {
            root.dismissFromKeyboard()
          }
          event.accepted = true
          return
        }
        if (root.helpOpen) {
          if (event.text === "?" || event.key === Qt.Key_Question) root.closeHelp()
          event.accepted = true
          return
        }
        if (root.keyboardInputBlocked()) return
        if (event.text === "?" || event.key === Qt.Key_Question) {
          root.openHelp()
        } else if (root.currentTab === "status"
            && event.key === Qt.Key_R
            && !(event.modifiers & (Qt.ControlModifier | Qt.AltModifier | Qt.MetaModifier))) {
          root.manualRefresh()
        } else if (root.pluginHeaderActionVisible
            && event.key === Qt.Key_U
            && !(event.modifiers & (Qt.ControlModifier | Qt.AltModifier | Qt.MetaModifier))) {
          if (root.pluginReloadRequired) root.openHelp()
          else root.showUpdateDetails()
        } else if (event.text === "1" || event.key === Qt.Key_1) {
          root.selectTab(0)
        } else if (event.text === "2" || event.key === Qt.Key_2) {
          root.selectTab(1)
        } else if (event.text === "3" || event.key === Qt.Key_3) {
          root.selectTab(2)
        } else if (event.key === Qt.Key_Left) {
          root.moveKeyboardCursor(-1, 0)
        } else if (event.key === Qt.Key_Right) {
          root.moveKeyboardCursor(1, 0)
        } else if (event.key === Qt.Key_Up) {
          root.moveKeyboardCursor(0, -1)
        } else if (event.key === Qt.Key_Down) {
          root.moveKeyboardCursor(0, 1)
        } else if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter || event.key === Qt.Key_Space) {
          root.activateKeyboardCursor()
        } else if (event.key === Qt.Key_Tab || event.key === Qt.Key_Backtab) {
          var tabDirection = (event.modifiers & Qt.ShiftModifier) || event.key === Qt.Key_Backtab ? -1 : 1
          if (root.sourceEditorOpen) root.moveKeyboardCursor(0, tabDirection)
          else root.switchPanel(tabDirection)
        } else {
          return
        }
        event.accepted = true
      }

      Flickable {
        id: panelScroll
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

          Image {
            id: headerLogo
            width: height * 503 / 575
            height: Style.space(28)
            anchors.verticalCenter: parent.verticalCenter
            source: Qt.resolvedUrl("assets/gas-icon.png")
            fillMode: Image.PreserveAspectFit
            smooth: true
            mipmap: true
            asynchronous: true
          }

          Row {
            id: headerTitle
            width: parent.width - headerLogo.width - helpButton.width - refreshButton.width
              - parent.spacing * 3
              - (updateButton.visible ? updateButton.width + parent.spacing : 0)
            anchors.verticalCenter: parent.verticalCenter
            spacing: Style.spacing.sm

            Text {
              id: gasTitle
              anchors.verticalCenter: parent.verticalCenter
              text: "GAS"
              color: root.foreground
              font.family: Style.font.family
              font.pixelSize: Style.font.title
              font.bold: true
            }

            Text {
              width: parent.width - gasTitle.width - parent.spacing
              anchors.verticalCenter: parent.verticalCenter
              text: "(Git Actions Status)"
              color: Qt.darker(root.foreground, 1.3)
              font.family: Style.font.family
              font.pixelSize: Style.font.bodySmall
              elide: Text.ElideRight
            }
          }

          Button {
            id: updateButton
            visible: root.pluginHeaderActionVisible
            anchors.verticalCenter: parent.verticalCenter
            text: root.pluginReloadRequired ? "RELOAD" : "UPDATE"
            tooltipText: root.pluginReloadRequired
              ? "Reload GAS to use the installed update"
              : root.updateLabel() + " update available · Press U for details"
            bordered: false
            foreground: root.checkingColor
            fontSize: Style.font.caption
            horizontalPadding: Style.spacing.sm
            verticalPadding: 0
            onClicked: {
              if (root.pluginReloadRequired) root.openHelp()
              else root.showUpdateDetails()
            }
          }

          PanelActionButton {
            id: helpButton
            anchors.verticalCenter: parent.verticalCenter
            iconText: "?"
            tooltipText: "Help (?)"
            foreground: root.foreground
            onClicked: root.toggleHelp()
          }

          PanelActionButton {
            id: refreshButton
            anchors.verticalCenter: parent.verticalCenter
            iconText: "󰑐"
            tooltipText: root.currentTab === "status" ? "Refresh (R)" : "Refresh"
            foreground: root.foreground
            onClicked: root.manualRefresh()
          }
        }

        Row {
          width: parent.width
          spacing: Style.spacing.md

          Button {
            id: statusTabButton
            width: (parent.width - parent.spacing * 2) / 3
            text: "Status"
            selected: root.currentTab === "status"
            bordered: true
            foreground: root.foreground
            onClicked: root.selectTab(0)

            Rectangle {
              anchors.left: parent.left
              anchors.right: parent.right
              anchors.bottom: parent.bottom
              anchors.leftMargin: Style.spacing.sm
              anchors.rightMargin: Style.spacing.sm
              height: Math.max(Style.focusBorderWidth, Style.normalBorderWidth)
              radius: height / 2
              color: Style.selectedStateColor(root.foreground, Color.accent)
              visible: root.keyboardCursorActive && root.focusSection === "tabs" && root.tabCursorIndex === 0
              enabled: false
              z: 2
            }
          }

          Button {
            id: reposTabButton
            width: (parent.width - parent.spacing * 2) / 3
            text: "Repos"
            selected: root.currentTab === "repos"
            bordered: true
            foreground: root.foreground
            onClicked: root.selectTab(1)

            Rectangle {
              anchors.left: parent.left
              anchors.right: parent.right
              anchors.bottom: parent.bottom
              anchors.leftMargin: Style.spacing.sm
              anchors.rightMargin: Style.spacing.sm
              height: Math.max(Style.focusBorderWidth, Style.normalBorderWidth)
              radius: height / 2
              color: Style.selectedStateColor(root.foreground, Color.accent)
              visible: root.keyboardCursorActive && root.focusSection === "tabs" && root.tabCursorIndex === 1
              enabled: false
              z: 2
            }
          }

          Button {
            id: setupTabButton
            width: (parent.width - parent.spacing * 2) / 3
            text: "Setup"
            selected: root.currentTab === "setup"
            bordered: true
            foreground: root.foreground
            onClicked: root.selectTab(2)

            Rectangle {
              anchors.left: parent.left
              anchors.right: parent.right
              anchors.bottom: parent.bottom
              anchors.leftMargin: Style.spacing.sm
              anchors.rightMargin: Style.spacing.sm
              height: Math.max(Style.focusBorderWidth, Style.normalBorderWidth)
              radius: height / 2
              color: Style.selectedStateColor(root.foreground, Color.accent)
              visible: root.keyboardCursorActive && root.focusSection === "tabs" && root.tabCursorIndex === 2
              enabled: false
              z: 2
            }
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
              ? "No repositories are being watched. Open Repos to choose some."
              : root.activeRepositoryCount() === 0
              ? "All selected repositories are paused. Open Repos to resume one."
              : root.stateLabel(root.overallState) + " · watching " + root.activeRepositoryCount()
                + " across " + root.selectedSourceCount() + (root.selectedSourceCount() === 1 ? " source" : " sources")
            color: root.stateColor
            font.family: Style.font.family
            font.pixelSize: Style.font.body
            wrapMode: Text.WordWrap
          }

          Text {
            visible: root.runs.length === 0 && root.activeRepositoryCount() > 0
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
            id: runRepeater
            model: root.runs

            RunStatusButton {
              required property var modelData
              width: statusPage.width
              hasCursor: root.targetHasCursor(this)
              foreground: root.foreground
              repository: modelData.repo || ""
              providerIcon: root.providerIcon(modelData)
              branch: modelData.branch || ""
              statusText: root.recentActionStatusLabel(modelData)
              statusColor: root.runColor(modelData.state)
              tooltipText: root.recentActionTooltip(modelData)
              onClicked: if (modelData.url) Qt.openUrlExternally(modelData.url)
            }
          }
        }

        Column {
          id: reposPage
          visible: root.currentTab === "repos"
          width: parent.width
          spacing: Style.spacing.lg

          PanelSectionHeader {
            text: "REPOSITORIES"
            foreground: root.foreground
          }

          Text {
            width: parent.width
            text: "Choose repositories from every configured source."
            color: Qt.darker(root.foreground, 1.3)
            font.family: Style.font.family
            font.pixelSize: Style.font.caption
            wrapMode: Text.WordWrap
          }

          MultiSelect {
            id: repoPicker
            width: parent.width
            label: "SELECT REPOSITORY"
            values: []
            optionsCommand: [root.backend, "options"]
            placeholderText: "Search…"
            noSelectionText: "Search…"
            emptyText: "No repositories found from configured sources"
            foreground: root.foreground
            hasCursor: root.targetHasCursor(this)
            onChanged: function(values) { root.addRepositorySelection(values) }
          }

          PanelSectionHeader {
            visible: root.selectedRepos.length > 0
            text: "SELECTED REPOSITORIES"
            foreground: root.foreground
          }

          Text {
            visible: root.selectedRepos.length > 0
            width: parent.width
            text: "Pause temporarily stops polling and push checks. Remove stops watching entirely."
            color: Qt.darker(root.foreground, 1.3)
            font.family: Style.font.family
            font.pixelSize: Style.font.caption
            wrapMode: Text.WordWrap
          }

          Repeater {
            id: selectedRepoRepeater
            model: root.selectedRepos

            Column {
              required property var modelData
              width: reposPage.width
              spacing: Style.spacing.sm

              function keyboardTargets() {
                return [pauseRepositoryButton, removeRepositoryButton]
              }

              Text {
                width: parent.width
                text: root.selectedRepositoryLabel(modelData)
                color: root.isRepositoryPaused(modelData)
                  ? Qt.darker(root.foreground, 1.5) : root.foreground
                font.family: Style.font.family
                font.pixelSize: Style.font.body
                font.bold: true
                elide: Text.ElideRight
              }

              Text {
                visible: root.isRepositoryPaused(modelData)
                width: parent.width
                text: "Paused · no polling or push checks"
                color: Qt.darker(root.foreground, 1.5)
                font.family: Style.font.family
                font.pixelSize: Style.font.caption
              }

              Row {
                width: parent.width
                spacing: Style.spacing.md

                Button {
                  id: pauseRepositoryButton
                  text: root.isRepositoryPaused(modelData) ? "󰐊  Resume" : "󰏤  Pause"
                  tooltipText: (root.isRepositoryPaused(modelData) ? "Resume " : "Pause ")
                    + root.selectedRepositoryLabel(modelData)
                  bordered: true
                  hasCursor: root.targetHasCursor(this)
                  foreground: root.foreground
                  enabled: !selectionProcess.running && !pauseProcess.running
                  onClicked: root.toggleRepositoryPause(modelData)
                }

                Button {
                  id: removeRepositoryButton
                  text: "󰅖  Remove"
                  tooltipText: "Stop watching " + root.selectedRepositoryLabel(modelData)
                  bordered: true
                  hasCursor: root.targetHasCursor(this)
                  foreground: root.urgent
                  enabled: !selectionProcess.running && !pauseProcess.running
                  onClicked: root.requestDeselectRepository(modelData)
                }
              }
            }
          }
        }

        Column {
          id: setupPage
          visible: root.currentTab === "setup"
          width: parent.width
          spacing: Style.spacing.lg

          Column {
            visible: root.pluginUpdateAvailable
            width: parent.width
            spacing: Style.spacing.sm

            PanelSectionHeader {
              text: "UPDATE AVAILABLE"
              foreground: root.checkingColor
            }

            Text {
              width: parent.width
              text: root.updateLabel() + " is a published release. Updates are not installed automatically and marketplace verification is not checked by GAS."
              color: root.foreground
              font.family: Style.font.family
              font.pixelSize: Style.font.body
              font.bold: true
              wrapMode: Text.WordWrap
            }

            Text {
              width: parent.width
              text: "Press U to review the update, then run: " + root.pluginUpdateCommand
              color: Qt.darker(root.foreground, 1.3)
              font.family: Style.font.family
              font.pixelSize: Style.font.caption
              wrapMode: Text.WordWrap
            }

            Button {
              id: viewUpdateButton
              width: parent.width
              text: "View full release notes"
              bordered: true
              hasCursor: root.targetHasCursor(this)
              foreground: root.checkingColor
              onClicked: Qt.openUrlExternally(root.updateURL())
            }

            Item {
              width: parent.width
              height: Style.spacing.lg

              Rectangle {
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.verticalCenter: parent.verticalCenter
                height: 1
                color: Qt.darker(root.foreground, 1.8)
              }
            }
          }

          PanelSectionHeader {
            text: "LAUNCHER"
            foreground: root.foreground
          }

          Text {
            width: parent.width
            text: root.launcherState === "installed"
              ? "Installed. Search for GAS with Super+Space or run gas from a terminal."
              : root.launcherState === "outdated"
              ? "A newer launcher script, desktop entry, or icon is available."
              : "Install an app launcher entry and the gas terminal command."
            color: root.launcherState === "installed"
              ? root.successColor : Qt.darker(root.foreground, 1.3)
            font.family: Style.font.family
            font.pixelSize: Style.font.caption
            wrapMode: Text.WordWrap
          }

          Button {
            id: launcherButton
            width: parent.width
            text: launcherProcess.running
              ? launcherProcess.actionKind === "status"
              ? "Checking launcher…"
              : launcherProcess.actionKind === "remove"
              ? "Removing launcher…"
              : "Installing launcher…"
              : root.launcherState === "installed"
              ? "Remove launcher"
              : root.launcherState === "outdated"
              ? "Update launcher"
              : "Install launcher"
            bordered: true
            hasCursor: root.targetHasCursor(this)
            foreground: root.launcherState === "installed"
              ? root.successColor : root.foreground
            enabled: !launcherProcess.running
            onClicked: root.toggleLauncher()
          }

          Text {
            visible: root.launcherMessage !== ""
            width: parent.width
            text: root.launcherMessage
            color: root.launcherState === "installed"
              ? root.successColor : root.foreground
            font.family: Style.font.family
            font.pixelSize: Style.font.caption
            wrapMode: Text.WordWrap
          }

          Item {
            width: parent.width
            height: Style.spacing.lg

            Rectangle {
              anchors.left: parent.left
              anchors.right: parent.right
              anchors.verticalCenter: parent.verticalCenter
              height: 1
              color: Qt.darker(root.foreground, 1.8)
            }
          }

          PanelSectionHeader {
            text: "LOCAL PROJECT FOLDER"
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
              hasCursor: root.targetHasCursor(this)
              onEditingFinished: if (text !== root.projectRoot) root.saveRoot(text)
              Keys.onPressed: function(event) { root.handleTextFieldNavigation(event, rootField) }
            }

            Button {
              id: browseButton
              text: "Browse"
              bordered: true
              hasCursor: root.targetHasCursor(this)
              foreground: root.foreground
              onClicked: root.openFolderPicker()
            }
          }

          PanelSectionHeader {
            text: "MONITORING"
            foreground: root.foreground
          }

          Dropdown {
            id: modeDropdown
            width: parent.width
            label: "MODE"
            value: root.monitoringMode
            options: [
              { value: "hybrid", label: "On push + scheduled polling" },
              { value: "push", label: "On push only" },
              { value: "interval", label: "Scheduled polling only" }
            ]
            foreground: root.foreground
            hasCursor: root.targetHasCursor(this)
            onChanged: function(value) {
              root.monitoringMode = value
              root.saveMonitoring()
            }
          }

          Dropdown {
            id: backgroundDropdown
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
            hasCursor: root.targetHasCursor(this)
            onChanged: function(value) {
              root.pollingInterval = Number(value)
              root.saveMonitoring()
            }
          }

          Dropdown {
            id: activeDropdown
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
            hasCursor: root.targetHasCursor(this)
            onChanged: function(value) {
              root.activePollingInterval = Number(value)
              root.saveMonitoring()
            }
          }

          Dropdown {
            id: timeoutDropdown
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
            hasCursor: root.targetHasCursor(this)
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

          Item {
            width: parent.width
            height: Style.spacing.lg

            Rectangle {
              anchors.left: parent.left
              anchors.right: parent.right
              anchors.verticalCenter: parent.verticalCenter
              height: 1
              color: Qt.darker(root.foreground, 1.8)
            }
          }

          PanelSectionHeader {
            text: "CONNECTIONS"
            foreground: root.foreground
          }

          Text {
            width: parent.width
            text: "GitHub CLI is used automatically when you are signed in with gh. Add another connection for an additional GitHub account or a Forgejo, Gitea, or GitLab server."
            color: Qt.darker(root.foreground, 1.3)
            font.family: Style.font.family
            font.pixelSize: Style.font.caption
            wrapMode: Text.WordWrap
          }

          Button {
            id: addConnectionButton
            width: parent.width
            text: "Add another connection"
            bordered: true
            hasCursor: root.targetHasCursor(this)
            foreground: root.foreground
            enabled: !sourceActionProcess.running
            onClicked: root.beginAddSource("")
          }

          Text {
            visible: root.sourceActionError !== ""
            width: parent.width
            text: root.sourceActionError
            color: root.urgent
            font.family: Style.font.family
            font.pixelSize: Style.font.caption
            wrapMode: Text.WordWrap
          }

          Text {
            visible: root.sources.length === 0
            width: parent.width
            text: "No connections configured yet."
            color: Qt.darker(root.foreground, 1.3)
            font.family: Style.font.family
            font.pixelSize: Style.font.caption
            wrapMode: Text.WordWrap
          }

          Repeater {
            id: sourceRepeater
            model: root.sources

            Column {
              required property var modelData
              width: setupPage.width
              spacing: Style.spacing.sm

              function keyboardTargets() {
                return [sourceTestButton, sourceEditButton, sourceRemoveButton]
              }

              Text {
                width: parent.width
                text: root.sourceDisplayName(modelData)
                color: root.foreground
                font.family: Style.font.family
                font.pixelSize: Style.font.body
                font.bold: true
              }

              Text {
                width: parent.width
                text: root.sourceConnectionDetail(modelData)
                color: Qt.darker(root.foreground, 1.3)
                font.family: Style.font.family
                font.pixelSize: Style.font.caption
                elide: Text.ElideRight
              }

              Text {
                width: parent.width
                text: root.sourceSummary(modelData)
                color: root.sourceSummaryColor(modelData)
                font.family: Style.font.family
                font.pixelSize: Style.font.caption
                wrapMode: Text.WordWrap
              }

              Row {
                width: parent.width
                spacing: Style.spacing.md

                Button {
                  id: sourceTestButton
                  text: root.sourceTestButtonLabel(String(modelData.id || ""))
                  bordered: true
                  hasCursor: root.targetHasCursor(this)
                  foreground: {
                    var sourceId = String(modelData.id || "")
                    if (root.activeTestSourceId === sourceId) return root.checkingColor
                    if (root.lastTestSourceId === sourceId)
                      return root.lastTestState === "success" ? root.successColor : root.urgent
                    return root.foreground
                  }
                  enabled: !sourceActionProcess.running
                  onClicked: root.testSource(String(modelData.id || ""))
                }

                Button {
                  id: sourceEditButton
                  visible: root.sourceIsEditable(modelData)
                  text: selected ? "Close" : "Edit"
                  selected: root.sourceEditorOpen
                    && root.editingSourceId === String(modelData.id || "")
                  bordered: true
                  hasCursor: root.targetHasCursor(this)
                  foreground: root.foreground
                  enabled: !sourceActionProcess.running
                  onClicked: root.toggleSourceEdit(modelData)
                }

                Button {
                  id: sourceRemoveButton
                  visible: root.sourceIsEditable(modelData)
                  text: "Remove"
                  bordered: true
                  hasCursor: root.targetHasCursor(this)
                  foreground: root.urgent
                  enabled: !sourceActionProcess.running
                  onClicked: root.requestRemoveSource(modelData)
                }
              }

              Rectangle {
                width: parent.width
                height: 1
                color: Qt.darker(root.foreground, 1.8)
              }
            }
          }
        }
        }
      }
    }

    Item {
      anchors.fill: parent
      visible: root.sourceEditorOpen
      z: 8

      Rectangle {
        anchors.fill: parent
        color: Util.alpha(Color.background, 0.72)

        MouseArea {
          anchors.fill: parent
          onClicked: if (!sourceActionProcess.running) root.cancelSourceEdit()
        }
      }

      BorderSurface {
        id: connectionEditorCard
        readonly property real naturalHeight: connectionEditorContent.implicitHeight
          + contentTopInset + contentBottomInset

        width: Math.min(parent.width - Style.space(24), Style.space(440))
        height: Math.min(naturalHeight, parent.height - Style.space(24))
        anchors.centerIn: parent
        color: Color.background
        borderSpec: Border.flat(
          Style.selectedStateColor(root.foreground, Color.accent),
          Math.max(1, Style.normalBorderWidth))
        padding: Style.space(16)
        radius: Style.cornerRadius

        MouseArea {
          anchors.fill: parent
          onClicked: function(mouse) { mouse.accepted = true }
        }

        Flickable {
          id: connectionEditorScroll
          anchors.fill: parent
          anchors.leftMargin: connectionEditorCard.contentLeftInset
          anchors.rightMargin: connectionEditorCard.contentRightInset
          anchors.topMargin: connectionEditorCard.contentTopInset
          anchors.bottomMargin: connectionEditorCard.contentBottomInset
          contentWidth: width
          contentHeight: connectionEditorContent.implicitHeight
          clip: true
          boundsBehavior: Flickable.StopAtBounds

          Column {
            id: connectionEditorContent
            width: connectionEditorScroll.width
            spacing: Style.spacing.md

            Row {
              width: parent.width
              spacing: Style.spacing.md

              Text {
                width: parent.width - closeConnectionEditorButton.width - parent.spacing
                text: root.editingSourceId === "" ? "Add another connection" : "Edit connection"
                color: root.foreground
                font.family: Style.font.family
                font.pixelSize: Style.font.title
                font.bold: true
              }

              PanelActionButton {
                id: closeConnectionEditorButton
                iconText: "×"
                tooltipText: "Close connection editor"
                foreground: root.foreground
                enabled: !sourceActionProcess.running
                onClicked: root.cancelSourceEdit()
              }
            }

            Rectangle {
              width: parent.width
              height: Math.max(1, Style.normalBorderWidth)
              color: Util.alpha(root.foreground, Style.normalBorderAlpha)
            }

            Dropdown {
              id: connectionTypeDropdown
              visible: root.editingSourceId === ""
              width: parent.width
              label: "CONNECTION TYPE"
              value: root.sourceTypeDraft
              options: [
                { value: "", label: "Select source" },
                { value: "github-token", label: "GitHub (access token)" },
                { value: "forgejo", label: "Forgejo" },
                { value: "gitea", label: "Gitea" },
                { value: "gitlab", label: "GitLab" }
              ]
              foreground: root.foreground
              hasCursor: root.targetHasCursor(this)
              onChanged: function(value) {
                root.sourceTypeDraft = value
                root.sourceUrlDraft = ""
                root.sourceActionError = ""
              }
            }

            Column {
              visible: root.editingSourceId !== ""
              width: parent.width
              spacing: Style.spacing.xs

              PanelSectionHeader {
                text: "CONNECTION TYPE"
                foreground: root.foreground
              }

              Text {
                width: parent.width
                text: root.sourceTypeDraft === "github-token" ? "GitHub (access token)"
                  : root.sourceTypeDraft === "gitea" ? "Gitea"
                  : root.sourceTypeDraft === "gitlab" ? "GitLab" : "Forgejo"
                color: root.foreground
                font.family: Style.font.family
                font.pixelSize: Style.font.body
              }
            }

            Column {
              visible: root.sourceTypeDraft !== ""
              width: parent.width
              spacing: Style.spacing.xs

              PanelSectionHeader {
                text: "NAME"
                foreground: root.foreground
              }

              TextField {
                id: sourceNameField
                width: parent.width
                text: root.sourceNameDraft
                placeholderText: root.sourceTypeDraft === "github-token"
                  ? "e.g. Work GitHub"
                  : root.sourceTypeDraft === "gitea"
                  ? "e.g. Local Gitea"
                  : root.sourceTypeDraft === "gitlab"
                  ? "e.g. Work GitLab"
                  : "e.g. Local Forgejo"
                foreground: root.foreground
                hasCursor: root.targetHasCursor(this)
                onTextChanged: if (text !== root.sourceNameDraft) root.sourceNameDraft = text
                Keys.onPressed: function(event) { root.handleTextFieldNavigation(event, sourceNameField) }
              }
            }

            Column {
              visible: root.sourceTypeDraft === "forgejo" || root.sourceTypeDraft === "gitea"
                || root.sourceTypeDraft === "gitlab"
              width: parent.width
              spacing: Style.spacing.xs

              PanelSectionHeader {
                text: "SERVER URL"
                foreground: root.foreground
              }

              TextField {
                id: sourceUrlField
                width: parent.width
                text: root.sourceUrlDraft
                placeholderText: root.sourceTypeDraft === "gitea"
                  ? "http://gitea.localhost:3100"
                  : root.sourceTypeDraft === "gitlab"
                  ? "https://gitlab.com"
                  : "http://forgejo.localhost:3000"
                foreground: root.foreground
                hasCursor: root.targetHasCursor(this)
                onTextChanged: if (text !== root.sourceUrlDraft) root.sourceUrlDraft = text
                Keys.onPressed: function(event) { root.handleTextFieldNavigation(event, sourceUrlField) }
              }
            }

            Column {
              visible: root.sourceTypeDraft !== ""
              width: parent.width
              spacing: Style.spacing.xs

              PanelSectionHeader {
                text: "ACCESS TOKEN"
                foreground: root.foreground
              }

              TextField {
                id: sourceTokenField
                width: parent.width
                text: root.sourceTokenDraft
                password: true
                placeholderText: root.editingSourceId === ""
                  ? "Paste API token"
                  : "Leave blank to keep current token"
                foreground: root.foreground
                hasCursor: root.targetHasCursor(this)
                onTextChanged: if (text !== root.sourceTokenDraft) root.sourceTokenDraft = text
                Keys.onPressed: function(event) { root.handleTextFieldNavigation(event, sourceTokenField) }
              }
            }

            Text {
              visible: root.sourceTypeDraft !== "github-token" && root.insecureRemoteSource()
              width: parent.width
              text: "Warning: this connection uses HTTP, so its token is not protected by TLS."
              color: root.urgent
              font.family: Style.font.family
              font.pixelSize: Style.font.caption
              wrapMode: Text.WordWrap
            }

            Text {
              visible: root.sourceTypeDraft === "github-token"
              width: parent.width
              text: "Use a fine-grained token with Actions: read access for the repositories you want to monitor. The token is stored in the desktop keyring."
              color: Qt.darker(root.foreground, 1.3)
              font.family: Style.font.family
              font.pixelSize: Style.font.caption
              wrapMode: Text.WordWrap
            }

            Text {
              visible: root.sourceTypeDraft === "gitlab"
              width: parent.width
              text: "Use a personal access token with the read_api scope. The token is stored in the desktop keyring."
              color: Qt.darker(root.foreground, 1.3)
              font.family: Style.font.family
              font.pixelSize: Style.font.caption
              wrapMode: Text.WordWrap
            }

            Text {
              visible: root.sourceActionError !== ""
              width: parent.width
              text: root.sourceActionError
              color: root.urgent
              font.family: Style.font.family
              font.pixelSize: Style.font.caption
              wrapMode: Text.WordWrap
            }

            Row {
              width: parent.width
              spacing: Style.spacing.md

              Button {
                id: cancelSourceButton
                width: (parent.width - parent.spacing) / 2
                text: "Cancel"
                bordered: true
                hasCursor: root.targetHasCursor(this)
                foreground: root.foreground
                enabled: !sourceActionProcess.running
                onClicked: root.cancelSourceEdit()
              }

              Button {
                id: saveSourceButton
                width: (parent.width - parent.spacing) / 2
                text: sourceActionProcess.running ? "Connecting…" : "Save connection"
                bordered: true
                hasCursor: root.targetHasCursor(this)
                foreground: root.foreground
                enabled: !sourceActionProcess.running
                  && root.sourceTypeDraft !== ""
                  && root.sourceNameDraft.trim() !== ""
                  && (root.sourceTypeDraft === "github-token" || root.sourceUrlDraft.trim() !== "")
                  && (root.editingSourceId !== "" || root.sourceTokenDraft !== "")
                onClicked: root.saveSource()
              }
            }
          }
        }
      }
    }

    Item {
      id: updateDialog
      anchors.fill: parent
      visible: root.updateDialogOpen
      z: 9

      property int selectedIndex: 1

      function handleKey(event) {
        if (!root.updateDialogOpen) return false

        if (event.key === Qt.Key_Escape) {
          root.closeUpdateDetails()
          return true
        }
        if (event.key === Qt.Key_C
            && (event.modifiers & (Qt.ControlModifier | Qt.MetaModifier))
            && !(event.modifiers & Qt.AltModifier)) {
          root.copyPluginUpdateCommand()
          return true
        }
        if (event.key === Qt.Key_Left || event.key === Qt.Key_Right
            || event.key === Qt.Key_Tab || event.key === Qt.Key_Backtab) {
          selectedIndex = selectedIndex === 0 ? 1 : 0
          return true
        }
        if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter
            || event.key === Qt.Key_Space) {
          if (selectedIndex === 0) Qt.openUrlExternally(root.updateURL())
          else root.closeUpdateDetails()
          return true
        }
        return true
      }

      Rectangle {
        anchors.fill: parent
        color: Util.alpha(Color.background, 0.72)

        MouseArea {
          anchors.fill: parent
          onClicked: root.closeUpdateDetails()
        }
      }

      BorderSurface {
        id: updateDialogCard
        readonly property real naturalHeight: updateDialogContent.implicitHeight
          + contentTopInset + contentBottomInset

        width: Math.min(parent.width - Style.space(24), Style.space(400))
        height: Math.min(naturalHeight, parent.height - Style.space(24))
        anchors.centerIn: parent
        color: Color.background
        borderSpec: Border.flat(root.checkingColor,
          Math.max(1, Style.normalBorderWidth))
        padding: Style.space(18)
        radius: Style.cornerRadius

        MouseArea {
          anchors.fill: parent
          onClicked: function(mouse) { mouse.accepted = true }
        }

        Flickable {
          anchors.fill: parent
          anchors.leftMargin: updateDialogCard.contentLeftInset
          anchors.rightMargin: updateDialogCard.contentRightInset
          anchors.topMargin: updateDialogCard.contentTopInset
          anchors.bottomMargin: updateDialogCard.contentBottomInset
          contentWidth: width
          contentHeight: updateDialogContent.implicitHeight
          clip: true
          boundsBehavior: Flickable.StopAtBounds

          Column {
            id: updateDialogContent
            width: parent.width
            spacing: Style.spacing.md

            Text {
              width: parent.width
              text: root.updateLabel() + " is available"
              color: root.checkingColor
              font.family: Style.font.family
              font.pixelSize: Style.font.title
              font.bold: true
            }

            Column {
              visible: root.pluginReleaseNotes.length > 0
              width: parent.width
              spacing: Style.spacing.sm

              Text {
                width: parent.width
                text: "WHAT'S NEW"
                color: root.checkingColor
                font.family: Style.font.family
                font.pixelSize: Style.font.caption
                font.bold: true
              }

              Repeater {
                model: root.pluginReleaseNotes

                Row {
                  required property var modelData
                  width: parent.width
                  spacing: Style.spacing.sm

                  Text {
                    id: releaseNoteBullet
                    width: Style.space(10)
                    text: "•"
                    color: root.checkingColor
                    font.family: Style.font.family
                    font.pixelSize: Style.font.body
                  }

                  Text {
                    width: parent.width - releaseNoteBullet.width - parent.spacing
                    text: String(modelData)
                    color: root.foreground
                    font.family: Style.font.family
                    font.pixelSize: Style.font.bodySmall
                    wrapMode: Text.WordWrap
                  }
                }
              }
            }

            Text {
              visible: root.pluginReleaseNotes.length === 0
              width: parent.width
              text: "A new published release is ready. Open the full release notes to review its changes."
              color: root.foreground
              font.family: Style.font.family
              font.pixelSize: Style.font.body
              wrapMode: Text.WordWrap
            }

            Text {
              width: parent.width
              text: "TO UPDATE"
              color: root.checkingColor
              font.family: Style.font.family
              font.pixelSize: Style.font.caption
              font.bold: true
            }

            Text {
              width: parent.width
              text: "Close GAS, then run this command in a terminal:"
              color: root.foreground
              font.family: Style.font.family
              font.pixelSize: Style.font.bodySmall
              wrapMode: Text.WordWrap
            }

            BorderSurface {
              id: updateCommandSurface
              width: parent.width
              height: updateCommandContent.implicitHeight
                + contentTopInset + contentBottomInset
              color: Util.alpha(
                root.pluginUpdateCommandCopyState === "failed" ? root.urgent : root.checkingColor,
                root.pluginUpdateCommandCopyState !== "idle"
                  || updateCommandMouse.containsMouse ? 0.12 : 0.04)
              borderSpec: Border.flat(
                root.pluginUpdateCommandCopyState === "failed"
                  ? root.urgent
                  : root.pluginUpdateCommandCopyState !== "idle"
                    || updateCommandMouse.containsMouse
                  ? root.checkingColor
                  : Util.alpha(root.foreground, 0.35),
                Math.max(1, Style.normalBorderWidth))
              padding: Style.spacing.md
              radius: Style.cornerRadius

              Column {
                id: updateCommandContent
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.top: parent.top
                anchors.leftMargin: parent.contentLeftInset
                anchors.rightMargin: parent.contentRightInset
                anchors.topMargin: parent.contentTopInset
                spacing: Style.spacing.xs

                Text {
                  width: parent.width
                  text: root.pluginUpdateCommand
                  color: root.foreground
                  font.family: Style.font.family
                  font.pixelSize: Style.font.caption
                  font.bold: true
                  wrapMode: Text.WrapAnywhere
                }

                Text {
                  width: parent.width
                  text: root.pluginUpdateCommandCopyState === "copying"
                    ? "Copying…"
                    : root.pluginUpdateCommandCopyState === "copied"
                    ? "✓  Copied to clipboard"
                    : root.pluginUpdateCommandCopyState === "failed"
                    ? "Could not copy to clipboard"
                    : "󰆏  Click to copy  ·  Ctrl+C / Super+C"
                  color: root.pluginUpdateCommandCopyState === "failed"
                    ? root.urgent : root.checkingColor
                  font.family: Style.font.family
                  font.pixelSize: Style.font.caption
                }
              }

              MouseArea {
                id: updateCommandMouse
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: root.copyPluginUpdateCommand()
              }
            }

            Text {
              width: parent.width
              text: "GAS never installs an update automatically. Only published releases trigger this notification."
              color: Qt.darker(root.foreground, 1.3)
              font.family: Style.font.family
              font.pixelSize: Style.font.caption
              wrapMode: Text.WordWrap
            }

            Row {
              width: parent.width
              spacing: Style.spacing.md

              Button {
                width: (parent.width - parent.spacing) / 2
                text: "Full release notes"
                bordered: true
                selected: updateDialog.selectedIndex === 0
                foreground: root.checkingColor
                onHovered: function(isHovered) {
                  if (isHovered) updateDialog.selectedIndex = 0
                }
                onClicked: Qt.openUrlExternally(root.updateURL())
              }

              Button {
                width: (parent.width - parent.spacing) / 2
                text: "Close"
                bordered: true
                selected: updateDialog.selectedIndex === 1
                foreground: root.foreground
                onHovered: function(isHovered) {
                  if (isHovered) updateDialog.selectedIndex = 1
                }
                onClicked: root.closeUpdateDetails()
              }
            }
          }
        }
      }
    }

    Item {
      anchors.fill: parent
      visible: root.helpOpen
      z: 9

      Rectangle {
        anchors.fill: parent
        color: Util.alpha(Color.background, 0.72)

        MouseArea {
          anchors.fill: parent
          onClicked: root.closeHelp()
        }
      }

      BorderSurface {
        id: helpCard
        readonly property real naturalHeight: helpContent.implicitHeight
          + contentTopInset + contentBottomInset

        width: Math.min(parent.width - Style.space(24), Style.space(380))
        height: Math.min(naturalHeight, parent.height - Style.space(24))
        anchors.centerIn: parent
        color: Color.background
        borderSpec: Border.flat(
          Style.selectedStateColor(root.foreground, Color.accent),
          Math.max(1, Style.normalBorderWidth))
        padding: Style.space(16)
        radius: Style.cornerRadius

        MouseArea {
          anchors.fill: parent
          onClicked: function(mouse) { mouse.accepted = true }
        }

        Flickable {
          id: helpScroll
          anchors.fill: parent
          anchors.leftMargin: helpCard.contentLeftInset
          anchors.rightMargin: helpCard.contentRightInset
          anchors.topMargin: helpCard.contentTopInset
          anchors.bottomMargin: helpCard.contentBottomInset
          contentWidth: width
          contentHeight: helpContent.implicitHeight
          clip: true
          boundsBehavior: Flickable.StopAtBounds

          Column {
            id: helpContent
            width: helpScroll.width
            spacing: Style.spacing.md

          Row {
            width: parent.width
            spacing: Style.spacing.md

            Text {
              width: parent.width - closeHelpButton.width - parent.spacing
              text: "GAS help"
              color: root.foreground
              font.family: Style.font.family
              font.pixelSize: Style.font.title
              font.bold: true
            }

            PanelActionButton {
              id: closeHelpButton
              iconText: "×"
              tooltipText: "Close help"
              foreground: root.foreground
              onClicked: root.closeHelp()
            }
          }

          Row {
            width: parent.width
            spacing: Style.spacing.md

            Text {
              width: parent.width - manualUpdateCheckButton.width - parent.spacing
              anchors.verticalCenter: parent.verticalCenter
              text: root.pluginReloadRequired
                ? "Loaded v" + root.loadedPluginVersion
                  + "\nInstalled v" + root.installedPluginVersion
                : root.installedPluginVersion !== ""
                ? "Version " + root.installedPluginVersion
                : "Version unavailable"
              color: Qt.darker(root.foreground, 1.3)
              font.family: Style.font.family
              font.pixelSize: Style.font.caption
              wrapMode: Text.WordWrap
            }

            Button {
              id: manualUpdateCheckButton
              anchors.verticalCenter: parent.verticalCenter
              text: root.pluginReloadRequired
                ? "Reload GAS"
                : (pluginUpdateProcess.running ? "Checking…" : "Check for updates")
              tooltipText: root.pluginReloadRequired
                ? "Restart the Omarchy shell to load GAS v" + root.installedPluginVersion
                : "Check GitHub for a published GAS release"
              bordered: true
              foreground: root.checkingColor
              fontSize: Style.font.caption
              horizontalPadding: Style.spacing.sm
              verticalPadding: Style.spacing.xs
              enabled: root.pluginReloadRequired || !pluginUpdateProcess.running
              onClicked: {
                if (root.pluginReloadRequired) root.requestPluginReload()
                else root.manuallyCheckForPluginUpdate()
              }
            }
          }

          Text {
            visible: root.pluginReloadRequired
            width: parent.width
            text: "GAS was updated on disk. Reload it to use the new version; the Omarchy bar will briefly disappear."
            color: root.foreground
            font.family: Style.font.family
            font.pixelSize: Style.font.caption
            wrapMode: Text.WordWrap
          }

          Text {
            visible: root.pluginUpdateMessage !== "" && !root.pluginReloadRequired
            width: parent.width
            text: root.pluginUpdateMessage
            color: root.pluginUpdateState === "current"
              ? root.successColor : Qt.darker(root.foreground, 1.3)
            font.family: Style.font.family
            font.pixelSize: Style.font.caption
            wrapMode: Text.WordWrap
          }

          Text {
            width: parent.width
            text: "Keyboard and launcher shortcuts"
            color: Qt.darker(root.foreground, 1.3)
            font.family: Style.font.family
            font.pixelSize: Style.font.caption
          }

          Rectangle {
            width: parent.width
            height: Math.max(1, Style.normalBorderWidth)
            color: Util.alpha(root.foreground, Style.normalBorderAlpha)
          }

          Repeater {
            model: [
              { keys: "1  2  3", action: "Switch directly to Status, Repos, or Setup" },
              { keys: "←  →", action: "Move between tabs" },
              { keys: "↑  ↓", action: "Move through controls" },
              { keys: "Enter / Space", action: "Activate the highlighted control" },
              { keys: "R", action: "Refresh while on the Status tab" },
              { keys: "U", action: root.pluginReloadRequired
                  ? "Open Help to reload GAS" : "Show available GAS update details" },
              { keys: "Esc", action: "Close help, a dialog, or GAS" },
              { keys: "?", action: "Open or close this help" },
              { keys: "Tab / Shift+Tab", action: "Move to the next or previous bar panel" },
              { keys: "gas", action: "Open GAS from the app launcher" },
              { keys: "Click bar icon", action: "Open GAS" },
              { keys: "Right-click icon", action: "Refresh action status" }
            ]

            Row {
              required property var modelData
              width: helpContent.width
              spacing: Style.spacing.md

              BorderSurface {
                id: shortcutKey
                width: Style.space(116)
                height: Math.max(Style.space(26), shortcutKeyText.implicitHeight + Style.spacing.sm)
                anchors.verticalCenter: parent.verticalCenter
                color: Style.normalFillFor(root.foreground, Color.accent)
                borderSpec: Border.controlSpec("normal", root.foreground, Color.accent)
                radius: Style.cornerRadius

                Text {
                  id: shortcutKeyText
                  anchors.centerIn: parent
                  text: modelData.keys
                  color: Style.selectedStateColor(root.foreground, Color.accent)
                  font.family: Style.font.family
                  font.pixelSize: Style.font.caption
                  font.bold: true
                }
              }

              Text {
                width: parent.width - shortcutKey.width - parent.spacing
                anchors.verticalCenter: parent.verticalCenter
                text: modelData.action
                color: root.foreground
                font.family: Style.font.family
                font.pixelSize: Style.font.caption
                wrapMode: Text.WordWrap
              }
            }
          }

            Text {
              width: parent.width
              text: "Press ? or Esc to return."
              color: Qt.darker(root.foreground, 1.3)
              font.family: Style.font.family
              font.pixelSize: Style.font.caption
              horizontalAlignment: Text.AlignRight
            }
          }
        }
      }
    }

    ConfirmDialog {
      id: reloadConfirm

      anchors.fill: parent
      opened: root.reloadConfirmOpen
      z: 11
      message: "Reload GAS now? The Omarchy bar will briefly disappear while the shell restarts."
      confirmText: "Reload GAS"
      background: Color.background
      foreground: root.foreground
      onCanceled: root.cancelPluginReload()
      onConfirmed: root.confirmPluginReload()
    }

    ConfirmDialog {
      id: deselectConfirm

      anchors.fill: parent
      opened: root.deselectConfirmOpen
      z: 10
      message: "Stop watching " + root.selectedRepositoryLabel(root.pendingDeselectRepository) + "?"
      confirmText: "Stop watching"
      background: Color.background
      foreground: root.foreground
      onCanceled: root.cancelDeselectRepository()
      onConfirmed: root.confirmDeselectRepository()
    }

    ConfirmDialog {
      id: removeSourceConfirm

      anchors.fill: parent
      opened: root.removeSourceConfirmOpen
      z: 10
      message: "Remove " + root.pendingRemoveSourceName + " and stop watching its repositories?"
      confirmText: "Remove connection"
      background: Color.background
      foreground: root.foreground
      onCanceled: root.cancelRemoveSource()
      onConfirmed: root.confirmRemoveSource()
    }
  }
}
