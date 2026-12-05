import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Wayland

Item {
  id: root

  property var shell: null
  property var manifest: null

  // Some Omarchy 4.x releases (from 4.0.3) strip __sourceDir from third-party manifests
  // (upstream issues #7 and #10); fall back to this file's own location.
  readonly property string sourceDir: {
    if (manifest && manifest.__sourceDir) return String(manifest.__sourceDir)
    var url = String(Qt.resolvedUrl(".."))
    if (url.indexOf("file://") !== 0) return ""
    return decodeURIComponent(url.substring(7)).replace(/\/+$/, "")
  }
  readonly property string controllerPath: sourceDir === "" ? "" : sourceDir + "/bin/localsend-controller"

  // The receiver switch. Off stops the daemon entirely: nothing listens on
  // the LocalSend port and nothing is announced. Remembered across restarts
  // in $XDG_STATE_HOME/omarchy/localsend-receiver.
  readonly property string receiverStatePath: {
    var stateHome = Quickshell.env("XDG_STATE_HOME")
    if (!stateHome) stateHome = Quickshell.env("HOME") + "/.local/state"
    return stateHome + "/omarchy/localsend-receiver"
  }
  property bool receiverEnabled: true

  // Settings from the panel's Settings view, in
  // $XDG_STATE_HOME/omarchy/localsend-settings.json. An empty name or folder
  // means the default: the LocalSend app's name or the host name, and the
  // XDG Downloads folder. Both reach the daemon as argv, never a shell string.
  readonly property string settingsPath: {
    var stateHome = Quickshell.env("XDG_STATE_HOME")
    if (!stateHome) stateHome = Quickshell.env("HOME") + "/.local/state"
    return stateHome + "/omarchy/localsend-settings.json"
  }
  readonly property int maxAliasLength: 64
  property string customAlias: ""
  property string customDestination: ""
  property bool notificationsEnabled: true
  // Open the panel when a request arrives, instead of only flashing the icon.
  property bool openOnRequest: true
  // When the service last opened the panel itself; the widget holds back the
  // answer keys for a moment after, so a keystroke meant for another window
  // cannot accept or decline.
  property double autoOpenedAt: 0
  // Away: hide from nearby devices after this many minutes without keyboard
  // or mouse input (0 = never), and while the session is locked. Both come
  // back on their own when you do; the receiver switch is left as it was.
  readonly property var idleChoices: [0, 5, 10, 15, 30, 60]
  property int hideAfterIdleMinutes: 0
  property bool hideWhenLocked: true
  property bool _idle: false
  property bool _barLocked: false
  readonly property bool sessionLocked: _barLocked || !!(shell && shell.sessionLocked)
  // Hidden because you are away. Waits for a running transfer to finish.
  property bool awayHidden: false
  property string awayReason: ""
  readonly property bool shouldRun: receiverEnabled && !awayHidden

  property bool ready: false
  property string phase: "starting"
  property string lastError: ""
  property string actionStatus: ""
  property var daemon: ({})
  property var devices: []
  property var incoming: null
  property var transfers: []
  property string payloadKind: ""
  property var selectedPaths: []
  property string payloadLabel: ""

  readonly property bool choosing: chooserProcess.running
  readonly property bool busy: choosing || rpcProcess.running
  readonly property int onlineDeviceCount: {
    var count = 0
    for (var i = 0; i < devices.length; i++) if (devices[i] && devices[i].online === true) count++
    return count
  }
  readonly property bool hasActiveTransfer: {
    for (var i = 0; i < transfers.length; i++) {
      var state = String(transfers[i] && transfers[i].state || "")
      if (state === "preparing" || state === "transferring" || state === "cancelling") return true
    }
    return false
  }

  // True once the controller announces `changed` events (controller 2.0.4+);
  // older controllers keep the 1.5 s snapshot poll.
  property bool _eventDriven: false
  property bool _intentionalStop: false
  property bool _restartRequested: false
  property int _restartAttempt: 0
  property var _rpcQueue: []
  property var _currentRpc: null
  property string _rpcOutput: ""
  property string _rpcError: ""
  property bool _rpcTimedOut: false
  property bool _snapshotQueued: false
  property int _snapshotFailures: 0
  property string _chooserMode: ""
  property string _chooserOutput: ""
  property string _chooserError: ""
  property var _notifiedRequests: ({})

  function concise(text) {
    var value = String(text || "").replace(/\s+/g, " ").trim()
    return value.length > 180 ? value.substring(0, 177) + "..." : value
  }

  function safeRemote(text) {
    return String(text || "Unknown device")
      .replace(/[\u0000-\u001f\u007f]/g, " ")
      .replace(/[<>&]/g, "")
      .replace(/\s+/g, " ")
      .trim()
      .substring(0, 120)
  }

  function formatBytes(value) {
    var bytes = Number(value || 0)
    if (!isFinite(bytes) || bytes < 0) bytes = 0
    var units = ["B", "KB", "MB", "GB", "TB"]
    var index = 0
    while (bytes >= 1024 && index < units.length - 1) {
      bytes /= 1024
      index++
    }
    var precision = index === 0 ? 0 : (bytes >= 10 ? 1 : 2)
    return bytes.toFixed(precision) + " " + units[index]
  }

  function baseName(path) {
    var parts = String(path || "").split("/")
    return parts.length > 0 ? parts[parts.length - 1] : String(path || "")
  }

  function setReceiverEnabled(enabled) {
    var on = enabled === true
    if (on === receiverEnabled) return
    receiverEnabled = on
    receiverStateFile.setText(on ? "on\n" : "off\n")
    syncRunning()
  }

  function toggleReceiver() {
    setReceiverEnabled(!receiverEnabled)
  }

  // The daemon rejects control characters and anything over 128 characters;
  // this keeps names to what fits a LocalSend device list.
  function cleanAlias(text) {
    return String(text || "").replace(/[\u0000-\u001f\u007f]/g, "").trim().substring(0, maxAliasLength)
  }

  function validDestination(path) {
    var value = String(path || "")
    return value === "" || (value.charAt(0) === "/" && value.length <= 4096 && !/[\u0000-\u001f\u007f]/.test(value))
  }

  function loadSettings() {
    var raw = String(settingsFile.text() || "")
    if (raw === "" || raw.length > 16384) return
    var parsed = null
    try { parsed = JSON.parse(raw) } catch (error) { return }
    if (!parsed || typeof parsed !== "object") return
    customAlias = cleanAlias(parsed.alias)
    customDestination = validDestination(parsed.destination) ? String(parsed.destination || "") : ""
    notificationsEnabled = parsed.notifications !== false
    openOnRequest = parsed.openOnRequest !== false
    hideWhenLocked = parsed.hideWhenLocked !== false
    var minutes = Number(parsed.hideAfterIdleMinutes)
    hideAfterIdleMinutes = idleChoices.indexOf(minutes) !== -1 ? minutes : 0
  }

  function saveSettings() {
    settingsFile.setText(JSON.stringify({
      alias: customAlias,
      destination: customDestination,
      notifications: notificationsEnabled,
      openOnRequest: openOnRequest,
      hideAfterIdleMinutes: hideAfterIdleMinutes,
      hideWhenLocked: hideWhenLocked
    }, null, 2) + "\n")
  }

  // A new name or folder needs a daemon restart, which declines a waiting
  // request and cancels a transfer: refuse while one is in progress.
  function settingsBlocked() {
    if (incoming || hasActiveTransfer) {
      lastError = "Finish or cancel the current transfer first"
      actionStatusTimer.restart()
      return true
    }
    return false
  }

  function applyDaemonSettings() {
    lastError = ""
    saveSettings()
    if (receiverEnabled) restartDaemon()
  }

  function setAlias(text) {
    var name = cleanAlias(text)
    if (name === customAlias) return true
    if (settingsBlocked()) return false
    customAlias = name
    applyDaemonSettings()
    actionStatus = name === "" ? "Using the default device name" : "Device name changed"
    actionStatusTimer.restart()
    return true
  }

  function setDestination(path) {
    var folder = String(path || "")
    if (!validDestination(folder) || folder === customDestination) return
    if (settingsBlocked()) return
    customDestination = folder
    applyDaemonSettings()
    actionStatus = folder === "" ? "Saving to Downloads" : "Save folder changed"
    actionStatusTimer.restart()
  }

  function chooseDestination() {
    if (settingsBlocked()) return
    startChooser("destination")
  }

  function setHideWhenLocked(enabled) {
    hideWhenLocked = enabled === true
    saveSettings()
    evaluateAway()
  }

  // Off, 5, 10, 15, 30, 60 minutes, then Off again.
  function cycleIdleMinutes() {
    var index = idleChoices.indexOf(hideAfterIdleMinutes)
    hideAfterIdleMinutes = idleChoices[(index + 1) % idleChoices.length]
    _idle = false
    saveSettings()
    evaluateAway()
  }

  // The bar knows the lock state; its widget passes it on.
  function setBarLocked(locked) {
    _barLocked = locked === true
  }

  function awayReasonNow() {
    if (hideWhenLocked && sessionLocked) return "locked"
    if (hideAfterIdleMinutes > 0 && _idle) return "idle"
    return ""
  }

  function evaluateAway() {
    var reason = awayReasonNow()
    if (reason === "") {
      awayHidden = false
      awayReason = ""
    } else if (awayHidden || !hasActiveTransfer) {
      // A transfer in progress finishes first; this runs again when it does.
      awayHidden = true
      awayReason = reason
    }
    syncRunning()
  }

  function syncRunning() {
    if (shouldRun) {
      if (!daemonProcess.running && !restartTimer.running && !launchTimer.running) {
        lastError = ""
        _restartAttempt = 0
        startDaemon()
      }
      return
    }
    stopDaemon()
  }

  function stopDaemon() {
    _intentionalStop = true
    restartTimer.stop()
    launchTimer.stop()
    startupTimeout.stop()
    _rpcQueue = []
    _snapshotQueued = false
    clearPayload()
    ready = false
    phase = receiverEnabled ? "away" : "off"
    lastError = ""
    actionStatus = ""
    // SIGTERM: the daemon declines a pending request and cancels an active
    // transfer before it exits.
    if (daemonProcess.running) daemonProcess.running = false
  }

  function setOpenOnRequest(enabled) {
    openOnRequest = enabled === true
    saveSettings()
  }

  function setNotifications(enabled) {
    notificationsEnabled = enabled === true
    saveSettings()
  }

  function resetSettings() {
    var restart = customAlias !== "" || customDestination !== ""
    if (restart && settingsBlocked()) return
    customAlias = ""
    customDestination = ""
    notificationsEnabled = true
    openOnRequest = true
    hideAfterIdleMinutes = 0
    hideWhenLocked = true
    saveSettings()
    evaluateAway()
    if (restart && receiverEnabled) restartDaemon()
    actionStatus = "Settings reset"
    actionStatusTimer.restart()
  }

  function startDaemon() {
    if (!shouldRun) {
      phase = receiverEnabled ? "away" : "off"
      return
    }
    if (controllerPath === "" || daemonProcess.running) return
    _intentionalStop = false
    ready = false
    phase = "starting"
    var command = ["setpriv", "--pdeathsig", "TERM", controllerPath, "daemon"]
    if (customAlias !== "") command.push("--alias", customAlias)
    if (customDestination !== "") command.push("--destination", customDestination)
    daemonProcess.command = command
    daemonProcess.running = true
  }

  function scheduleRestart(immediate) {
    if (_intentionalStop || !shouldRun || controllerPath === "") return
    var delay = immediate === true ? 200 : Math.min(30000, 1000 * Math.pow(2, Math.min(_restartAttempt, 5)))
    _restartAttempt++
    restartTimer.interval = delay
    restartTimer.restart()
  }

  function restartDaemon() {
    if (!shouldRun) return
    _restartRequested = true
    _intentionalStop = false
    ready = false
    phase = "restarting"
    _rpcQueue = []
    _snapshotQueued = false
    if (rpcProcess.running) rpcProcess.running = false
    if (daemonProcess.running) daemonProcess.running = false
    else scheduleRestart(true)
  }

  function handleDaemonLine(line) {
    var parsed = null
    try {
      parsed = JSON.parse(String(line || ""))
    } catch (error) {
      lastError = concise(line)
      return
    }
    if (parsed && parsed.event === "changed" && parsed.ok === true) {
      if (ready) queueSnapshot()
      return
    }
    if (parsed && parsed.event === "ready" && parsed.ok === true) {
      const events = parsed.result && parsed.result.events
      _eventDriven = events instanceof Array && events.indexOf("changed") !== -1
      ready = true
      phase = "running"
      lastError = ""
      _restartAttempt = 0
      startupTimeout.stop()
      queueSnapshot()
      return
    }
    if (parsed && parsed.ok === false && parsed.error) {
      lastError = concise(parsed.error.message || "LocalSend controller failed")
    }
  }

  function queueRpc(kind, args, successMessage, clearPayload) {
    if (!ready) {
      if (kind !== "snapshot") {
        lastError = "LocalSend receiver is not ready"
        actionStatusTimer.restart()
      }
      return
    }
    if (kind === "snapshot") {
      if (_snapshotQueued || (_currentRpc && _currentRpc.kind === "snapshot")) return
      _snapshotQueued = true
    }
    var queue = _rpcQueue.slice()
    queue.push({
      kind: kind,
      args: args,
      successMessage: successMessage || "",
      clearPayload: clearPayload === true
    })
    _rpcQueue = queue
    runNextRpc()
  }

  function queueSnapshot() {
    queueRpc("snapshot", ["snapshot"], "", false)
  }

  function runNextRpc() {
    if (rpcProcess.running || _currentRpc || _rpcQueue.length === 0 || controllerPath === "") return
    var queue = _rpcQueue.slice()
    _currentRpc = queue.shift()
    _rpcQueue = queue
    _rpcOutput = ""
    _rpcError = ""
    _rpcTimedOut = false
    rpcProcess.command = [controllerPath].concat(_currentRpc.args)
    rpcProcess.running = true
    rpcTimeout.restart()
  }

  function finishRpc(exitCode) {
    rpcTimeout.stop()
    var current = _currentRpc
    _currentRpc = null
    if (!current) {
      runNextRpc()
      return
    }
    if (current.kind === "snapshot") _snapshotQueued = false

    var raw = String(_rpcOutput || rpcStdout.text || "").trim()
    var response = null
    try {
      response = raw === "" ? null : JSON.parse(raw)
    } catch (error) {
      response = null
    }

    if (_rpcTimedOut || !response || response.ok !== true) {
      var message = _rpcTimedOut
        ? "Controller request timed out"
        : (response && response.error ? String(response.error.message || "Controller request failed") : concise(_rpcError || raw || "Controller request failed"))
      if (current.kind === "snapshot") {
        _snapshotFailures++
        if (_snapshotFailures >= 3 && daemonProcess.running) restartDaemon()
      } else {
        lastError = concise(message)
        actionStatus = ""
        actionStatusTimer.restart()
      }
    } else if (current.kind === "snapshot") {
      _snapshotFailures = 0
      applySnapshot(response.result)
    } else {
      if (current.clearPayload) clearPayload()
      lastError = ""
      actionStatus = current.successMessage
      if (actionStatus !== "") actionStatusTimer.restart()
      queueSnapshot()
    }
    runNextRpc()
  }

  function applySnapshot(snapshot) {
    if (!snapshot || !snapshot.daemon || !(snapshot.devices instanceof Array) || !(snapshot.transfers instanceof Array)) {
      lastError = "Controller returned an invalid snapshot"
      return
    }
    var previousRequest = incoming && incoming.id ? String(incoming.id) : ""
    daemon = snapshot.daemon
    devices = snapshot.devices
    incoming = snapshot.incoming || null
    transfers = snapshot.transfers
    ready = String(snapshot.daemon.status || "") === "running"
    phase = ready ? "running" : String(snapshot.daemon.status || "unavailable")
    if (snapshot.error && snapshot.error.message) lastError = concise(snapshot.error.message)
    if (incoming && incoming.id && String(incoming.id) !== previousRequest) {
      notifyIncoming(incoming)
      openForRequest()
    }
  }

  // Through the shell's own summon, as the notification's click does, so it
  // opens on the bar the shell chooses rather than on every monitor. Not over
  // a locked session.
  function openForRequest() {
    if (!openOnRequest || !shell || typeof shell.summon !== "function") return
    if (shell.sessionLocked === true) return
    autoOpenedAt = Date.now()
    shell.summon("io.github.nobledoodle.localsend")
  }

  function notifyIncoming(request) {
    var id = String(request.id || "")
    if (id === "" || _notifiedRequests[id] || !notificationsEnabled) return
    var next = ({})
    for (var key in _notifiedRequests) next[key] = _notifiedRequests[key]
    next[id] = true
    _notifiedRequests = next
    var sender = safeRemote(request.sender && request.sender.alias)
    var count = request.files instanceof Array ? request.files.length : 0
    var body = request.messagePreview !== null && request.messagePreview !== undefined
      ? "Clipboard text from " + sender
      : formatBytes(request.totalBytes) + " in " + count + (count === 1 ? " file" : " files") + " from " + sender
    Quickshell.execDetached([
      "omarchy-notification-send",
      "--app-name", "LocalSend",
      "--urgency", "normal",
      "--glyph", "󰒊",
      "--exec", "omarchy-shell -q shell summon io.github.nobledoodle.localsend",
      "Incoming LocalSend request",
      body
    ])
  }

  function refresh() {
    queueRpc("refresh", ["refresh"], "Searching for nearby devices", false)
  }

  function chooseFiles() {
    startChooser("files")
  }

  function chooseFolder() {
    startChooser("folder")
  }

  function startChooser(mode) {
    if (chooserProcess.running) return
    _chooserMode = mode
    _chooserOutput = ""
    _chooserError = ""
    chooserProcess.command = mode === "destination"
      ? ["omarchy-file-select", "--title", "Save LocalSend files to", "--directory"]
      : mode === "folder"
      ? ["omarchy-file-select", "--title", "Share a folder with LocalSend", "--directory"]
      : ["omarchy-file-select", "--title", "Share files with LocalSend", "--multiple"]
    chooserProcess.running = true
  }

  function chooseClipboard() {
    payloadKind = "clipboard"
    selectedPaths = []
    payloadLabel = "Clipboard text"
    actionStatus = "Choose a nearby device"
    actionStatusTimer.restart()
  }

  function finishChooser(exitCode) {
    if (exitCode === 1) return
    if (exitCode !== 0) {
      lastError = concise(_chooserError || "File chooser failed")
      actionStatusTimer.restart()
      return
    }
    var lines = String(_chooserOutput || chooserStdout.text || "").replace(/\r/g, "").split("\n")
    var paths = []
    for (var i = 0; i < lines.length; i++) if (lines[i].length > 0) paths.push(lines[i])
    if (paths.length === 0) return
    if (_chooserMode === "destination") {
      setDestination(paths[0])
      Quickshell.execDetached(["omarchy-shell", "-q", "shell", "summon", "io.github.nobledoodle.localsend"])
      return
    }
    payloadKind = "files"
    selectedPaths = paths
    payloadLabel = _chooserMode === "folder"
      ? "Folder: " + baseName(paths[0])
      : (paths.length === 1 ? baseName(paths[0]) : paths.length + " files selected")
    actionStatus = "Choose a nearby device"
    actionStatusTimer.restart()
    Quickshell.execDetached(["omarchy-shell", "-q", "shell", "summon", "io.github.nobledoodle.localsend"])
  }

  function clearPayload() {
    payloadKind = ""
    selectedPaths = []
    payloadLabel = ""
  }

  function sendToDevice(fingerprint) {
    var device = String(fingerprint || "")
    if (device === "" || payloadKind === "") return
    if (payloadKind === "clipboard") {
      queueRpc("send", ["send-clipboard", "--device", device], "Sending clipboard", true)
      return
    }
    var args = ["send-files", "--device", device]
    for (var i = 0; i < selectedPaths.length; i++) args.push("--path", String(selectedPaths[i]))
    queueRpc("send", args, "Transfer requested", true)
  }

  function acceptRequest(id) {
    queueRpc("accept", ["accept", "--request", String(id || "")], "Transfer accepted", false)
  }

  function declineRequest(id) {
    queueRpc("decline", ["decline", "--request", String(id || "")], "Transfer declined", false)
  }

  function cancelTransfer(id) {
    queueRpc("cancel", ["cancel", "--transfer", String(id || "")], "Cancelling transfer", false)
  }

  onControllerPathChanged: if (controllerPath !== "") launchTimer.restart()

  Component.onCompleted: {
    receiverEnabled = String(receiverStateFile.text() || "").trim() !== "off"
    loadSettings()
    if (!receiverEnabled) phase = "off"
    // Started while already locked: stay hidden from the first launch.
    var reason = awayReasonNow()
    awayHidden = reason !== ""
    awayReason = reason
  }

  onSessionLockedChanged: evaluateAway()
  on_IdleChanged: evaluateAway()
  onHasActiveTransferChanged: if (!hasActiveTransfer) evaluateAway()

  Component.onDestruction: {
    _intentionalStop = true
    restartTimer.stop()
    if (rpcProcess.running) rpcProcess.running = false
    if (chooserProcess.running) chooserProcess.running = false
    if (daemonProcess.running) daemonProcess.running = false
  }

  FileView {
    id: receiverStateFile
    path: root.receiverStatePath
    blockLoading: true
    atomicWrites: true
    printErrors: false
  }

  // Recreated whenever the period changes: a retimed IdleMonitor can keep a
  // stale idle state (the shell's idle service works around the same thing).
  Loader {
    id: idleLoader
    active: root.hideAfterIdleMinutes > 0
    property int minutes: root.hideAfterIdleMinutes
    onMinutesChanged: if (active) { active = false; active = Qt.binding(function() { return root.hideAfterIdleMinutes > 0 }) }
    sourceComponent: IdleMonitor {
      timeout: root.hideAfterIdleMinutes * 60
      // A playing video holds the session awake, and so this too.
      respectInhibitors: true
      onIsIdleChanged: root._idle = isIdle
      Component.onDestruction: root._idle = false
    }
  }

  FileView {
    id: settingsFile
    path: root.settingsPath
    blockLoading: true
    atomicWrites: true
    printErrors: false
  }

  Timer {
    id: launchTimer
    interval: 100
    repeat: false
    onTriggered: root.startDaemon()
  }

  Timer {
    id: restartTimer
    interval: 1000
    repeat: false
    onTriggered: root.startDaemon()
  }

  Timer {
    id: startupTimeout
    interval: 10000
    repeat: false
    onTriggered: {
      if (!root.ready && daemonProcess.running) {
        root.lastError = "LocalSend receiver did not become ready"
        daemonProcess.running = false
      }
    }
  }

  Timer {
    id: pollTimer
    // Progress is not evented, so active transfers still poll fast. Otherwise
    // an event-driven controller only needs a slow fallback poll (device
    // online/offline ageing produces no event).
    interval: root.hasActiveTransfer ? 450 : (root._eventDriven ? 15000 : (root.incoming ? 450 : 1500))
    repeat: true
    running: root.ready
    triggeredOnStart: true
    onTriggered: root.queueSnapshot()
  }

  Timer {
    id: rpcTimeout
    interval: 38000
    repeat: false
    onTriggered: {
      if (rpcProcess.running) {
        root._rpcTimedOut = true
        rpcProcess.running = false
      }
    }
  }

  Timer {
    id: actionStatusTimer
    interval: 3000
    repeat: false
    onTriggered: root.actionStatus = ""
  }

  Process {
    id: daemonProcess
    command: []
    running: false
    stdout: SplitParser { onRead: line => root.handleDaemonLine(line) }
    stderr: SplitParser {
      onRead: function(line) {
        var value = root.concise(line)
        if (value !== "" && !root.ready) root.lastError = value
      }
    }
    onStarted: {
      root.phase = "starting"
      startupTimeout.restart()
    }
    onExited: function(exitCode, exitStatus) {
      startupTimeout.stop()
      root.ready = false
      root._eventDriven = false
      root.phase = root.shouldRun ? "stopped" : (root.receiverEnabled ? "away" : "off")
      root.daemon = ({})
      root.devices = []
      root.incoming = null
      root.transfers = []
      root._rpcQueue = []
      root._snapshotQueued = false
      if (root._intentionalStop) return
      var immediate = root._restartRequested
      root._restartRequested = false
      root.scheduleRestart(immediate)
    }
  }

  Process {
    id: rpcProcess
    command: []
    running: false
    stdout: StdioCollector {
      id: rpcStdout
      waitForEnd: true
      onStreamFinished: root._rpcOutput = text
    }
    stderr: StdioCollector {
      id: rpcStderr
      waitForEnd: true
      onStreamFinished: root._rpcError = text
    }
    onExited: function(exitCode) { root.finishRpc(exitCode) }
  }

  Process {
    id: chooserProcess
    command: []
    running: false
    stdout: StdioCollector {
      id: chooserStdout
      waitForEnd: true
      onStreamFinished: root._chooserOutput = text
    }
    stderr: StdioCollector {
      waitForEnd: true
      onStreamFinished: root._chooserError = text
    }
    onExited: function(exitCode) { root.finishChooser(exitCode) }
  }
}
