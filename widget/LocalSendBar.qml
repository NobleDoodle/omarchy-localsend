import QtQuick
import QtQuick.Controls as QQC
import QtQuick.Layouts
import Quickshell
import Quickshell.Io
import qs.Commons
import qs.Commons as Commons
import qs.Ui

// Laid out like Omarchroma: a glyph header with Settings and About at its
// right, then rows of icon, label, key and switch. Every control shows the key
// that works it, and every key works without a mouse:
//   main      o receiver, f/d/c share, 1-9 send to device, a/n accept/decline,
//             x cancel transfer or clear selection, r search, s settings, ? about
//   settings  e device name, f save folder, t hide after inactivity, w hide
//             while locked, o open on request, n notifications, x reset, s back
//   about     g source, i issue, u upstream, ? back
// Escape leaves the name editor, then the view, then closes the panel.
Panel {
  id: root

  moduleName: "io.github.nobledoodle.localsend"
  ipcTarget: "io.github.nobledoodle.localsend"
  manageIpc: false

  readonly property var localsend: bar?.shell?.serviceFor("io.github.nobledoodle.localsend")
  readonly property color foreground: bar ? bar.foreground : Commons.Color.foreground
  readonly property color urgent: bar ? bar.urgent : Commons.Color.urgent
  readonly property color dim: Qt.darker(foreground, 1.55)
  readonly property color muted: Commons.Color.muted
  readonly property string fontFamily: bar ? bar.fontFamily : Style.font.family

  readonly property bool receiverOn: !localsend || localsend.receiverEnabled
  // On, but hidden for now because you are idle or the screen is locked.
  readonly property bool awayHidden: !!(localsend && localsend.receiverEnabled && localsend.awayHidden)
  readonly property bool visibleNow: receiverOn && !awayHidden
  readonly property string awayText: !localsend ? ""
    : localsend.awayReason === "locked" ? "while the screen is locked" : "while you are away"
  // The bar is told when the session locks; the service is not, so pass it on.
  readonly property bool barLocked: !!(bar && bar.sessionLocked)
  onBarLockedChanged: if (localsend) localsend.setBarLocked(barLocked)
  onLocalsendChanged: if (localsend) localsend.setBarLocked(barLocked)
  readonly property bool ready: !!(localsend && localsend.ready)
  readonly property bool hasIncoming: !!(localsend && localsend.incoming)
  readonly property bool payloadReady: !!(localsend && localsend.payloadKind !== "")
  // md-broadcast / md-broadcast-off, like Bluetooth's on and off glyphs.
  readonly property string barGlyph: visibleNow ? "\u{F1720}" : "\u{F1721}"
  readonly property string barTooltip: {
    if (!localsend) return "LocalSend"
    if (!receiverOn) return "LocalSend is off\nRight-click to turn it on"
    if (awayHidden) return "LocalSend is hidden " + awayText + "\nIt comes back when you do"
    if (hasIncoming) return "LocalSend: incoming request"
    if (!ready) return "LocalSend is starting"
    var count = localsend.onlineDeviceCount
    return "LocalSend: " + count + (count === 1 ? " device nearby" : " devices nearby") + "\nRight-click to turn it off"
  }

  readonly property var nearbyDevices: {
    var list = []
    if (!localsend || !(localsend.devices instanceof Array)) return list
    for (var i = 0; i < localsend.devices.length; i++) {
      var device = localsend.devices[i]
      if (device && device.online === true) list.push(device)
    }
    return list
  }
  // Digits 1-9 send to the device on that row; more than nine still list.
  readonly property int deviceKeys: Math.min(9, nearbyDevices.length)
  readonly property var visibleTransfers: {
    if (!localsend || !(localsend.transfers instanceof Array)) return []
    return localsend.transfers.slice(0, 6)
  }
  readonly property var activeTransfer: {
    for (var i = 0; i < visibleTransfers.length; i++) {
      var transfer = visibleTransfers[i]
      if (isTransferActive(transfer) && String(transfer.state || "") !== "cancelling") return transfer
    }
    return null
  }

  readonly property string sourceUrl: "https://github.com/NobleDoodle/omarchy-localsend"
  readonly property string issuesUrl: "https://github.com/NobleDoodle/omarchy-localsend/issues"
  readonly property string upstreamUrl: "https://github.com/cryptobredda/omarchy-localsend"

  property bool settingsOpen: false
  property bool aboutOpen: false
  property bool editingName: false
  // Set by the name field itself: a Column has no activeFocus of its own.
  property bool nameFocused: false
  readonly property bool mainShown: !settingsOpen && !aboutOpen

  readonly property string aliasShown: {
    if (!localsend) return ""
    if (localsend.daemon && localsend.daemon.alias) return String(localsend.daemon.alias)
    return localsend.customAlias
  }
  readonly property bool customSettings: !!(localsend
    && (localsend.customAlias !== "" || localsend.customDestination !== ""
        || !localsend.notificationsEnabled || !localsend.openOnRequest
        || localsend.hideAfterIdleMinutes > 0 || !localsend.hideWhenLocked))

  // True for a second after the service opened the panel for a request: the
  // panel takes the keyboard, so a letter typed for another window must not
  // land on a or n. The buttons wait too.
  property bool answerHeld: false
  readonly property bool canAnswer: hasIncoming && !answerHeld && !localsend.busy

  function showView(view) {
    editingName = false
    settingsOpen = view === "settings" ? !settingsOpen : false
    aboutOpen = view === "about" ? !aboutOpen : false
  }

  function openLink(url) {
    Qt.openUrlExternally(url)
    aboutOpen = false
    close()
  }

  function closeForChooser(kind) {
    close()
    if (!localsend) return
    if (kind === "folder") localsend.chooseFolder()
    else if (kind === "destination") localsend.chooseDestination()
    else localsend.chooseFiles()
  }

  function startEditingName() {
    if (!localsend) return
    editingName = true
  }

  function finishEditingName(save, text) {
    if (!editingName) return
    var keep = save && localsend ? localsend.setAlias(text) : true
    if (keep !== false) editingName = false
    Qt.callLater(function() { keyCatcher.forceActiveFocus() })
  }

  function sendToIndex(index) {
    if (!payloadReady || !localsend || localsend.busy) return
    if (index < 0 || index >= deviceKeys) return
    localsend.sendToDevice(nearbyDevices[index].fingerprint)
  }

  // x (or Delete): stop what is moving first, then let go of the selection.
  function cancelOrClear() {
    if (!localsend) return
    if (activeTransfer) localsend.cancelTransfer(activeTransfer.id)
    else if (payloadReady) localsend.clearPayload()
  }

  function handleKey(text) {
    if (!localsend) return
    var key = String(text || "").toLowerCase()
    if (key === "s") { showView("settings"); return }
    if (key === "?") { showView("about"); return }

    if (settingsOpen) {
      if (key === "e") startEditingName()
      else if (key === "f") closeForChooser("destination")
      else if (key === "n") localsend.setNotifications(!localsend.notificationsEnabled)
      else if (key === "o") localsend.setOpenOnRequest(!localsend.openOnRequest)
      else if (key === "t") localsend.cycleIdleMinutes()
      else if (key === "w") localsend.setHideWhenLocked(!localsend.hideWhenLocked)
      return
    }
    if (aboutOpen) {
      if (key === "g") openLink(sourceUrl)
      else if (key === "i") openLink(issuesUrl)
      else if (key === "u") openLink(upstreamUrl)
      return
    }

    if (key === "o") { localsend.toggleReceiver(); return }
    if (!ready) return
    if (canAnswer) {
      if (key === "a") { localsend.acceptRequest(localsend.incoming.id); return }
      if (key === "n") { localsend.declineRequest(localsend.incoming.id); return }
    }
    if (key === "r") localsend.refresh()
    else if (key === "f") closeForChooser("files")
    else if (key === "d") closeForChooser("folder")
    else if (key === "c") localsend.chooseClipboard()
    else {
      var digit = parseInt(key, 10)
      if (digit >= 1 && digit <= 9) sendToIndex(digit - 1)
    }
  }

  function deviceGlyph(type) {
    var value = String(type || "")
    if (value === "mobile") return "󰄜"
    if (value === "desktop") return "󰍹"
    if (value === "web") return "󰖟"
    if (value === "server") return "󰒋"
    return "󰇄"
  }

  function stateLabel(state) {
    var value = String(state || "")
    if (value === "preparing") return "WAITING"
    if (value === "transferring") return "TRANSFERRING"
    if (value === "cancelling") return "CANCELLING"
    if (value === "completed") return "COMPLETE"
    if (value === "declined") return "DECLINED"
    if (value === "cancelled") return "CANCELLED"
    if (value === "failed") return "FAILED"
    return value.toUpperCase()
  }

  // LocalSend text messages travel as one text/plain "file". Received ones are
  // copied to the clipboard and never written to disk, so they have no
  // destination path; sent ones have no source path.
  function isTextMessage(transfer) {
    if (!transfer || !(transfer.files instanceof Array) || transfer.files.length !== 1) return false
    var file = transfer.files[0]
    if (!file || String(file.mimeType || "").indexOf("text/") !== 0) return false
    if (String(transfer.direction || "") === "incoming")
      return String(transfer.state || "") === "completed" && !file.destinationPath
    return !file.sourcePath
  }

  function transferTitle(transfer) {
    if (!transfer) return "Transfer"
    if (isTextMessage(transfer)) return "Text message"
    var files = transfer.files instanceof Array ? transfer.files : []
    var count = Number(transfer.fileCount || files.length || 0)
    if (count === 1 && files.length > 0) return String(files[0].name || "1 item")
    return count + (count === 1 ? " item" : " items")
  }

  function transferMeta(transfer) {
    if (!transfer) return ""
    var direction = String(transfer.direction || "") === "incoming" ? "From " : "To "
    var alias = transfer.peer ? String(transfer.peer.alias || "Unknown device") : "Unknown device"
    return direction + alias + "  ·  " + (localsend ? localsend.formatBytes(transfer.totalBytes) : "")
  }

  function transferProgress(transfer) {
    if (!transfer) return 0
    var total = Number(transfer.totalBytes || 0)
    if (total <= 0) return String(transfer.state || "") === "completed" ? 1 : 0
    return Math.max(0, Math.min(1, Number(transfer.completedBytes || 0) / total))
  }

  function isTransferActive(transfer) {
    var state = String(transfer && transfer.state || "")
    return state === "preparing" || state === "transferring" || state === "cancelling"
  }

  function homeShort(path) {
    var value = String(path || "")
    var home = Quickshell.env("HOME")
    if (home && value.indexOf(home + "/") === 0) return "~" + value.substring(home.length)
    return value
  }

  readonly property string captionText: {
    if (!receiverOn) return "OFF  ·  HIDDEN FROM NEARBY DEVICES"
    if (awayHidden) return "HIDDEN " + awayText.toUpperCase()
    if (!localsend || !ready) return localsend ? String(localsend.phase || "starting").toUpperCase() : "STARTING"
    // The nearby count is on the devices heading; this line names you.
    return aliasShown !== "" ? "VISIBLE AS " + aliasShown.toUpperCase() : "RECEIVER READY"
  }

  readonly property string statusText: {
    if (!localsend) return ""
    if (localsend.actionStatus !== "") return localsend.actionStatus
    if (localsend.lastError !== "") return localsend.lastError
    if (!receiverOn) return "Off: nothing listens and nothing is announced."
    if (awayHidden) return "Hidden " + awayText + ". It comes back on its own."
    if (payloadReady) return "Pick a device to send to."
    return "Pick what to share, then a device."
  }
  readonly property bool statusIsError: !!(localsend && localsend.actionStatus === "" && localsend.lastError !== "")

  implicitWidth: button.implicitWidth
  implicitHeight: button.implicitHeight

  onOpenedChanged: {
    if (opened) {
      if (localsend) localsend.queueSnapshot()
      Qt.callLater(function() { keyCatcher.forceActiveFocus() })
    } else {
      editingName = false
    }
  }

  // A request opened the panel: show it on the main view, at the top.
  Connections {
    target: root.localsend
    function onAutoOpenedAtChanged() {
      root.answerHeld = true
      answerHoldTimer.restart()
      root.editingName = false
      root.settingsOpen = false
      root.aboutOpen = false
      panelFlick.contentY = 0
    }
  }

  Timer {
    id: answerHoldTimer
    interval: 1000
    onTriggered: root.answerHeld = false
  }

  IpcHandler {
    target: root.ipcTarget
    function open(): void { root.open() }
    function close(): void { root.close() }
    function show(): void { root.open() }
    function hide(): void { root.close() }
    function toggle(): void { root.toggle() }
    function refresh(): string { if (root.localsend) root.localsend.refresh(); return "ok" }
    function toggleReceiver(): void { if (root.localsend) root.localsend.toggleReceiver() }
  }

  BarIconButton {
    id: button
    anchors.fill: parent
    bar: root.bar
    text: root.barGlyph
    // An incoming request waits for a decision: urgent color, slow pulse.
    active: root.hasIncoming
    tooltipText: root.barTooltip
    onPressed: function(buttonCode) {
      if (buttonCode === Qt.RightButton) {
        if (root.localsend) root.localsend.toggleReceiver()
      } else if (buttonCode === Qt.MiddleButton) {
        if (root.localsend && root.receiverOn) root.localsend.refresh()
      } else {
        root.toggle()
      }
    }

    SequentialAnimation on opacity {
      // A zero duration (animations turned off) would spin; stay solid then.
      running: root.hasIncoming && Style.duration(650) > 0
      loops: Animation.Infinite
      onRunningChanged: if (!running) button.opacity = 1
      NumberAnimation { to: 0.5; duration: Style.duration(650); easing.type: Easing.InOutQuad }
      NumberAnimation { to: 1.0; duration: Style.duration(650); easing.type: Easing.InOutQuad }
    }
  }

  KeyboardPanel {
    id: panel
    anchorItem: button
    owner: root
    bar: root.bar
    open: root.opened
    focusTarget: keyCatcher
    contentWidth: panel.fittedContentWidth(Style.space(360))
    contentHeight: panel.fittedContentHeight(content.implicitHeight, Style.space(640))

    PanelKeyCatcher {
      id: keyCatcher
      anchors.fill: parent
      // The name editor takes every key while it has focus.
      blocked: root.nameFocused
      onCloseRequested: {
        if (root.editingName) root.finishEditingName(false, "")
        else if (root.settingsOpen) root.settingsOpen = false
        else if (root.aboutOpen) root.aboutOpen = false
        else root.close()
      }
      onTabRequested: function(direction) { root.switchPanel(direction) }
      onTextKey: function(text) { root.handleKey(text) }
      // PanelKeyCatcher turns x and Delete into this one signal.
      onDeleteRequested: {
        if (root.settingsOpen) { if (root.customSettings && root.localsend) root.localsend.resetSettings() }
        else if (root.mainShown) root.cancelOrClear()
      }

      Flickable {
        id: panelFlick
        anchors.fill: parent
        contentWidth: width
        contentHeight: content.implicitHeight
        clip: true
        boundsBehavior: Flickable.StopAtBounds
        flickableDirection: Flickable.VerticalFlick
        interactive: contentHeight > height
        QQC.ScrollBar.vertical: QQC.ScrollBar { policy: QQC.ScrollBar.AsNeeded }

        Column {
          id: content
          objectName: "localsendPanelContent"
          width: panelFlick.width
          spacing: Style.space(4)

          // Main view: a large mark, a bold title and a small tracked line.
          // Other views keep a title only. Settings and About sit at the
          // right of the main header.
          Item {
            id: header
            readonly property bool hero: root.mainShown
            width: content.width
            height: header.hero
              ? Math.max(heroIcon.implicitHeight, heroLabels.implicitHeight)
              : heading.implicitHeight

            Text {
              id: heroIcon
              visible: header.hero
              text: root.barGlyph
              textFormat: Text.PlainText
              color: root.hasIncoming ? root.urgent : (root.visibleNow ? root.foreground : root.dim)
              font.family: root.fontFamily
              font.pixelSize: Style.font.display
              anchors.left: parent.left
              anchors.verticalCenter: parent.verticalCenter
            }

            Column {
              id: heroLabels
              visible: header.hero
              anchors.left: heroIcon.right
              anchors.leftMargin: Style.space(14)
              anchors.right: headerIcons.left
              anchors.rightMargin: Style.space(8)
              anchors.verticalCenter: parent.verticalCenter
              spacing: Style.space(2)

              Text {
                width: parent.width
                text: "LocalSend"
                textFormat: Text.PlainText
                color: root.foreground
                font.family: root.fontFamily
                font.pixelSize: Style.font.title
                font.bold: true
                elide: Text.ElideRight
              }

              Text {
                width: parent.width
                text: root.captionText
                textFormat: Text.PlainText
                color: Qt.darker(root.foreground, 1.4)
                font.family: root.fontFamily
                font.pixelSize: Style.font.caption
                font.bold: true
                font.letterSpacing: 1.2
                elide: Text.ElideRight
              }
            }

            Text {
              id: heading
              visible: !header.hero
              anchors.left: parent.left
              anchors.right: parent.right
              anchors.verticalCenter: parent.verticalCenter
              text: root.settingsOpen ? "Settings" : "About"
              textFormat: Text.PlainText
              color: root.foreground
              font.family: root.fontFamily
              font.pixelSize: Style.font.title
              font.bold: true
              elide: Text.ElideRight
            }

            Row {
              id: headerIcons
              visible: header.hero
              anchors.right: parent.right
              anchors.top: parent.top
              spacing: Style.space(2)

              Button {
                iconText: "󰒓"
                tooltipText: "Settings  (s)"
                foreground: root.foreground
                onClicked: root.showView("settings")
              }

              Button {
                iconText: "󰘥"
                tooltipText: "About and help  (?)"
                foreground: root.foreground
                onClicked: root.showView("about")
              }
            }
          }

          // The fan panel's break between header and controls.
          Item { visible: header.hero; width: parent.width; height: Style.space(10) }
          PanelSeparator { visible: header.hero; foreground: root.foreground }
          Item { visible: header.hero; width: parent.width; height: Style.space(10) }

          // ---------------------------------------------------------------- main

          Text {
            visible: root.mainShown && root.statusText !== ""
            width: parent.width
            text: root.statusText
            textFormat: Text.PlainText
            color: root.statusIsError ? root.urgent : root.muted
            font.family: root.fontFamily
            font.pixelSize: Style.font.caption
            wrapMode: Text.WordWrap
            bottomPadding: Style.space(4)
          }

          KeyRow {
            visible: root.mainShown
            iconText: root.barGlyph
            label: "Visible to nearby devices"
            keyText: "o"
            hasSwitch: true
            checked: root.receiverOn
            onActivated: if (root.localsend) root.localsend.toggleReceiver()
          }

          // An incoming request: who, what, and the two answers with their keys.
          Column {
            visible: root.mainShown && root.hasIncoming
            width: parent.width
            topPadding: Style.space(8)
            spacing: Style.space(6)

            SectionCaption { text: "Incoming request"; color: root.urgent }

            BorderSurface {
              width: parent.width
              implicitHeight: incomingContent.implicitHeight + Style.space(20)
              color: Style.selectedFillFor(root.urgent, root.urgent)
              borderSpec: Border.flat(root.urgent, 1)
              radius: Style.cornerRadius

              Column {
                id: incomingContent
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.verticalCenter: parent.verticalCenter
                anchors.leftMargin: Style.space(10)
                anchors.rightMargin: Style.space(10)
                spacing: Style.space(6)

                Text {
                  width: parent.width
                  text: root.hasIncoming
                    ? String(root.localsend.incoming.sender.alias || "Unknown device")
                    : ""
                  color: root.foreground
                  font.family: root.fontFamily
                  font.pixelSize: Style.font.body
                  font.bold: true
                  elide: Text.ElideRight
                  textFormat: Text.PlainText
                }

                Text {
                  width: parent.width
                  text: {
                    if (!root.hasIncoming) return ""
                    var request = root.localsend.incoming
                    var files = request.files instanceof Array ? request.files.length : 0
                    return request.messagePreview !== null && request.messagePreview !== undefined
                      ? "Wants to share clipboard text"
                      : files + (files === 1 ? " file" : " files") + "  ·  " + root.localsend.formatBytes(request.totalBytes)
                  }
                  color: root.muted
                  font.family: root.fontFamily
                  font.pixelSize: Style.font.caption
                  elide: Text.ElideRight
                  textFormat: Text.PlainText
                }

                Text {
                  visible: root.hasIncoming && root.localsend.incoming.messagePreview !== null && root.localsend.incoming.messagePreview !== undefined
                  width: parent.width
                  text: visible ? String(root.localsend.incoming.messagePreview || "") : ""
                  color: root.foreground
                  font.family: root.fontFamily
                  font.pixelSize: Style.font.body
                  wrapMode: Text.Wrap
                  maximumLineCount: 4
                  elide: Text.ElideRight
                  textFormat: Text.PlainText
                }

                Row {
                  width: parent.width
                  spacing: Style.space(8)

                  Button {
                    width: (parent.width - parent.spacing) / 2
                    text: "Decline  (n)"
                    bordered: true
                    foreground: root.foreground
                    fontFamily: root.fontFamily
                    enabled: root.canAnswer
                    // The kit button does not dim itself when disabled.
                    opacity: root.canAnswer ? 1 : 0.45
                    Behavior on opacity { NumberAnimation { duration: Style.duration(180); easing.type: Easing.OutCubic } }
                    onClicked: if (root.hasIncoming) root.localsend.declineRequest(root.localsend.incoming.id)
                  }

                  Button {
                    width: (parent.width - parent.spacing) / 2
                    text: "Accept  (a)"
                    bordered: true
                    foreground: root.foreground
                    fontFamily: root.fontFamily
                    enabled: root.canAnswer
                    // The kit button does not dim itself when disabled.
                    opacity: root.canAnswer ? 1 : 0.45
                    Behavior on opacity { NumberAnimation { duration: Style.duration(180); easing.type: Easing.OutCubic } }
                    onClicked: if (root.hasIncoming) root.localsend.acceptRequest(root.localsend.incoming.id)
                  }
                }
              }
            }
          }

          SectionCaption { visible: root.mainShown && root.visibleNow; text: "Share" }

          KeyRow {
            visible: root.mainShown && root.visibleNow
            iconText: "󰈔"
            label: "Files..."
            keyText: "f"
            enabled: root.ready && !root.localsend.choosing
            trailingGlyph: root.payloadReady && root.localsend.payloadKind === "files"
              && String(root.localsend.payloadLabel).indexOf("Folder:") !== 0 ? "󰄬" : ""
            onActivated: root.closeForChooser("files")
          }

          KeyRow {
            visible: root.mainShown && root.visibleNow
            iconText: "󰉋"
            label: "Folder..."
            keyText: "d"
            enabled: root.ready && !root.localsend.choosing
            trailingGlyph: root.payloadReady
              && String(root.localsend.payloadLabel).indexOf("Folder:") === 0 ? "󰄬" : ""
            onActivated: root.closeForChooser("folder")
          }

          KeyRow {
            visible: root.mainShown && root.visibleNow
            iconText: "󰅇"
            label: "Clipboard text"
            keyText: "c"
            enabled: root.ready
            trailingGlyph: root.payloadReady && root.localsend.payloadKind === "clipboard" ? "󰄬" : ""
            onActivated: root.localsend.chooseClipboard()
          }

          KeyRow {
            visible: root.mainShown && root.visibleNow && root.payloadReady
            iconText: "󰒊"
            label: root.payloadReady ? root.localsend.payloadLabel : ""
            labelBold: true
            value: "Clear"
            keyText: "x"
            trailingGlyph: "󰅖"
            onActivated: root.localsend.clearPayload()
          }

          SectionCaption {
            visible: root.mainShown && root.visibleNow
            text: root.nearbyDevices.length > 0
              ? "Nearby devices  ·  " + root.nearbyDevices.length
              : "Nearby devices"
          }

          Text {
            visible: root.mainShown && root.visibleNow && root.nearbyDevices.length === 0
            width: parent.width
            text: root.ready ? "None found yet. Open LocalSend on the other device." : "Starting the receiver..."
            textFormat: Text.PlainText
            color: root.muted
            font.family: root.fontFamily
            font.pixelSize: Style.font.caption
            wrapMode: Text.WordWrap
          }

          Repeater {
            model: root.mainShown && root.visibleNow ? root.nearbyDevices : []

            KeyRow {
              required property var modelData
              required property int index
              iconText: root.deviceGlyph(modelData.type)
              label: String(modelData.alias || "Unknown device")
              value: String(modelData.model || "")
              keyText: index < 9 ? String(index + 1) : ""
              // Sends only once something is picked; until then it is a list.
              enabled: root.payloadReady && !root.localsend.busy
              dimmedWhenDisabled: false
              trailingGlyph: root.payloadReady ? "󰒊" : ""
              tooltip: root.payloadReady ? "Send to " + label + (keyText !== "" ? "  (" + keyText + ")" : "") : ""
              onActivated: root.localsend.sendToDevice(modelData.fingerprint)
            }
          }

          SectionCaption { visible: root.mainShown && root.visibleTransfers.length > 0; text: "Activity" }

          Repeater {
            model: root.mainShown ? root.visibleTransfers : []

            TransferRow {
              required property var modelData
              width: content.width
              transfer: modelData
            }
          }

          Item { visible: root.mainShown && root.visibleNow; width: parent.width; height: Style.space(6) }
          PanelSeparator { visible: root.mainShown && root.visibleNow; foreground: root.foreground }

          Button {
            visible: root.mainShown && root.visibleNow
            width: content.width
            text: root.localsend && root.localsend.daemon.refreshing ? "Searching..." : "Search for devices  (r)"
            iconText: "󰑐"
            foreground: root.foreground
            enabled: root.ready && !root.localsend.busy
            onClicked: root.localsend.refresh()
          }

          Text {
            visible: root.mainShown && !!(root.localsend && root.localsend.daemon.destination)
            width: parent.width
            topPadding: Style.space(4)
            text: visible ? "Received files save to " + root.homeShort(root.localsend.daemon.destination) : ""
            textFormat: Text.PlainText
            color: root.muted
            font.family: root.fontFamily
            font.pixelSize: Style.font.caption
            elide: Text.ElideMiddle
          }

          // ------------------------------------------------------------ settings

          Item { visible: root.settingsOpen; width: parent.width; height: Style.space(6) }

          KeyRow {
            visible: root.settingsOpen && !root.editingName
            iconText: "󰌢"
            label: "Device name"
            value: root.localsend
              ? (root.localsend.customAlias !== "" ? root.localsend.customAlias
                : (root.aliasShown !== "" ? root.aliasShown + " (default)" : "Default"))
              : ""
            keyText: "e"
            trailingGlyph: "󰏫"
            onActivated: root.startEditingName()
          }

          // Created only while editing: an editable text field in the shell
          // reads the clipboard on every change, so none exists otherwise.
          Loader {
            id: nameLoader
            active: root.settingsOpen && root.editingName
            visible: active
            width: content.width
            sourceComponent: Column {
              width: content.width
              spacing: Style.space(4)

              TextField {
                id: nameField
                width: parent.width
                foreground: root.foreground
                font.family: root.fontFamily
                maximumLength: root.localsend ? root.localsend.maxAliasLength : 64
                placeholderText: root.aliasShown !== "" ? root.aliasShown : "Device name"
                text: root.localsend ? root.localsend.customAlias : ""
                Component.onCompleted: { forceActiveFocus(); selectAll() }
                Component.onDestruction: root.nameFocused = false
                onActiveFocusChanged: {
                  root.nameFocused = activeFocus
                  // Clicking elsewhere in the panel leaves without saving.
                  if (!activeFocus && root.editingName) root.finishEditingName(false, "")
                }
                onAccepted: root.finishEditingName(true, text)
                Keys.onEscapePressed: function(event) {
                  root.finishEditingName(false, "")
                  event.accepted = true
                }
              }

              Text {
                width: parent.width
                text: "Enter saves, Esc cancels. Leave it empty for the default."
                textFormat: Text.PlainText
                color: root.muted
                font.family: root.fontFamily
                font.pixelSize: Style.font.caption
                wrapMode: Text.WordWrap
              }
            }
          }

          KeyRow {
            visible: root.settingsOpen
            iconText: "󰉋"
            label: "Save to"
            value: root.localsend
              ? (root.localsend.customDestination !== "" ? root.homeShort(root.localsend.customDestination)
                : (root.localsend.daemon.destination ? root.homeShort(root.localsend.daemon.destination) + " (default)" : "Downloads"))
              : ""
            valueElide: Text.ElideLeft
            keyText: "f"
            trailingGlyph: "󰝰"
            onActivated: root.closeForChooser("destination")
          }

          KeyRow {
            visible: root.settingsOpen
            iconText: "\u{F051F}"
            label: "Hide after inactivity"
            value: root.localsend && root.localsend.hideAfterIdleMinutes > 0
              ? root.localsend.hideAfterIdleMinutes + " min" : "Off"
            keyText: "t"
            trailingGlyph: "\u{F00E8}"
            tooltip: "Off, 5, 10, 15, 30 or 60 minutes without input  (t)"
            onActivated: root.localsend.cycleIdleMinutes()
          }

          KeyRow {
            visible: root.settingsOpen
            iconText: "\u{F033E}"
            label: "Hide while locked"
            keyText: "w"
            hasSwitch: true
            checked: !!(root.localsend && root.localsend.hideWhenLocked)
            onActivated: root.localsend.setHideWhenLocked(!root.localsend.hideWhenLocked)
          }

          KeyRow {
            visible: root.settingsOpen
            iconText: "\u{F03CB}"
            label: "Open the panel on a request"
            keyText: "o"
            hasSwitch: true
            checked: !!(root.localsend && root.localsend.openOnRequest)
            onActivated: root.localsend.setOpenOnRequest(!root.localsend.openOnRequest)
          }

          KeyRow {
            visible: root.settingsOpen
            iconText: "󰂚"
            label: "Notify on incoming requests"
            keyText: "n"
            hasSwitch: true
            checked: !!(root.localsend && root.localsend.notificationsEnabled)
            onActivated: root.localsend.setNotifications(!root.localsend.notificationsEnabled)
          }

          Text {
            visible: root.settingsOpen
            width: parent.width
            topPadding: Style.space(6)
            text: root.statusIsError ? root.statusText
              : "A new name or folder restarts the receiver. Hidden while away, it comes back when you do."
            textFormat: Text.PlainText
            color: root.statusIsError ? root.urgent : root.muted
            font.family: root.fontFamily
            font.pixelSize: Style.font.caption
            wrapMode: Text.WordWrap
          }

          Item { visible: root.settingsOpen; width: parent.width; height: Style.space(6) }
          PanelSeparator { visible: root.settingsOpen; foreground: root.foreground }

          Button {
            visible: root.settingsOpen && root.customSettings
            width: content.width
            text: "Reset to defaults  (x)"
            iconText: "󰑓"
            foreground: root.foreground
            onClicked: root.localsend.resetSettings()
          }

          Button {
            visible: root.settingsOpen
            width: content.width
            text: "Back  (s)"
            iconText: "󰌍"
            foreground: root.foreground
            onClicked: root.showView("settings")
          }

          // --------------------------------------------------------------- about

          Item { visible: root.aboutOpen; width: parent.width; height: Style.space(6) }

          Repeater {
            model: root.aboutOpen ? [
              { label: "Plugin", value: root.localsend && root.localsend.manifest ? String(root.localsend.manifest.version || "unknown") : "unknown" },
              { label: "Controller", value: root.localsend && root.localsend.daemon.controllerVersion ? String(root.localsend.daemon.controllerVersion) : "not running" },
              { label: "Port", value: root.localsend && root.localsend.daemon.port ? String(root.localsend.daemon.port) : "53317" },
              { label: "Fingerprint", value: root.localsend && root.localsend.daemon.fingerprint ? String(root.localsend.daemon.fingerprint).substring(0, 16) + "…" : "not running" },
              { label: "License", value: "MIT  ·  © cryptobredda, NobleDoodle" }
            ] : []
            delegate: Item {
              id: fact
              required property var modelData
              width: content.width
              height: Math.max(factLabel.implicitHeight, factValue.implicitHeight) + Style.space(4)

              Text {
                id: factLabel
                text: fact.modelData.label
                textFormat: Text.PlainText
                color: root.muted
                font.family: root.fontFamily
                font.pixelSize: Style.font.caption
                anchors.left: parent.left
                anchors.verticalCenter: parent.verticalCenter
              }

              Text {
                id: factValue
                text: fact.modelData.value
                textFormat: Text.PlainText
                color: root.foreground
                font.family: root.fontFamily
                font.pixelSize: Style.font.body
                horizontalAlignment: Text.AlignRight
                anchors.left: factLabel.right
                anchors.leftMargin: Style.space(10)
                anchors.right: parent.right
                anchors.verticalCenter: parent.verticalCenter
                elide: Text.ElideLeft
              }
            }
          }

          Item { visible: root.aboutOpen; width: parent.width; height: Style.space(6) }
          PanelSeparator { visible: root.aboutOpen; foreground: root.foreground }

          Button {
            visible: root.aboutOpen
            width: content.width
            text: "Source on GitHub  (g)"
            iconText: "󰊤"
            foreground: root.foreground
            onClicked: root.openLink(root.sourceUrl)
          }

          Button {
            visible: root.aboutOpen
            width: content.width
            text: "Report an issue  (i)"
            iconText: "󰘥"
            foreground: root.foreground
            onClicked: root.openLink(root.issuesUrl)
          }

          Button {
            visible: root.aboutOpen
            width: content.width
            text: "Original by cryptobredda  (u)"
            iconText: "󰓁"
            foreground: root.foreground
            onClicked: root.openLink(root.upstreamUrl)
          }

          Button {
            visible: root.aboutOpen
            width: content.width
            text: "Back  (?)"
            iconText: "󰌍"
            foreground: root.foreground
            onClicked: root.showView("about")
          }
        }
      }
    }
  }

  // A small muted heading between groups of rows, like Omarchroma's
  // "Show in panel".
  component SectionCaption: Text {
    width: content.width
    topPadding: Style.space(10)
    bottomPadding: Style.space(2)
    textFormat: Text.PlainText
    color: root.muted
    font.family: root.fontFamily
    font.pixelSize: Style.font.caption
    elide: Text.ElideRight
  }

  // Omarchroma's row: icon, label, an optional muted value, the key that
  // works it, then a switch or a glyph in the switch's column. The whole row
  // clicks.
  component KeyRow: Item {
    id: keyRow

    property string iconText: ""
    property string label: ""
    property bool labelBold: false
    property string value: ""
    property int valueElide: Text.ElideRight
    property string keyText: ""
    property bool hasSwitch: false
    property bool checked: false
    property string trailingGlyph: ""
    property string tooltip: ""
    property bool dimmedWhenDisabled: true
    signal activated()

    readonly property color tint: enabled || !dimmedWhenDisabled ? root.foreground : root.dim

    width: content.width
    height: Math.max(Style.spacing.controlHeight, rowLabel.implicitHeight)

    Rectangle {
      anchors.fill: parent
      anchors.leftMargin: -Style.space(4)
      anchors.rightMargin: -Style.space(4)
      radius: Style.cornerRadius
      color: rowMouse.containsMouse && keyRow.enabled && !keyRow.hasSwitch
        ? Style.hoverFillFor(root.foreground, Commons.Color.accent) : "transparent"
    }

    Text {
      id: rowIcon
      text: keyRow.iconText
      color: keyRow.tint
      font.family: root.fontFamily
      font.pixelSize: Style.font.body
      width: Style.space(18)
      anchors.left: parent.left
      anchors.verticalCenter: parent.verticalCenter
    }

    Text {
      id: rowLabel
      text: keyRow.label
      textFormat: Text.PlainText
      color: keyRow.tint
      font.family: root.fontFamily
      font.pixelSize: Style.font.body
      font.bold: keyRow.labelBold
      elide: Text.ElideRight
      width: Math.min(implicitWidth, rowKey.x - x - Style.space(10) - (rowValue.text !== "" ? Style.space(60) : 0))
      anchors.left: rowIcon.right
      anchors.leftMargin: Style.space(8)
      anchors.verticalCenter: parent.verticalCenter
    }

    Text {
      id: rowValue
      text: keyRow.value
      textFormat: Text.PlainText
      color: root.muted
      font.family: root.fontFamily
      font.pixelSize: Style.font.caption
      horizontalAlignment: Text.AlignRight
      elide: keyRow.valueElide
      anchors.left: rowLabel.right
      anchors.leftMargin: Style.space(10)
      anchors.right: rowKey.left
      anchors.rightMargin: Style.space(10)
      anchors.verticalCenter: parent.verticalCenter
    }

    Text {
      id: rowKey
      text: keyRow.keyText
      textFormat: Text.PlainText
      color: root.muted
      font.family: root.fontFamily
      font.pixelSize: Style.font.caption
      anchors.right: rowSwitch.left
      anchors.rightMargin: Style.space(10)
      anchors.verticalCenter: parent.verticalCenter
    }

    ToggleSwitch {
      id: rowSwitch
      opacity: keyRow.hasSwitch ? 1 : 0
      enabled: keyRow.hasSwitch
      checked: keyRow.checked
      foreground: root.foreground
      anchors.right: parent.right
      anchors.verticalCenter: parent.verticalCenter
      onToggled: keyRow.activated()
    }

    // In the switch's column, so keys stay lined up down the panel.
    Text {
      visible: !keyRow.hasSwitch && keyRow.trailingGlyph !== ""
      text: keyRow.trailingGlyph
      color: keyRow.tint
      font.family: root.fontFamily
      font.pixelSize: Style.font.body
      anchors.centerIn: rowSwitch
    }

    MouseArea {
      id: rowMouse
      anchors.fill: parent
      // The switch takes its own clicks.
      anchors.rightMargin: keyRow.hasSwitch ? rowSwitch.width : 0
      hoverEnabled: true
      enabled: keyRow.enabled
      cursorShape: keyRow.enabled ? Qt.PointingHandCursor : Qt.ArrowCursor
      onClicked: keyRow.activated()
    }

    PanelToolTip {
      visible: keyRow.tooltip !== "" && rowMouse.containsMouse
      text: keyRow.tooltip
      fontFamily: root.fontFamily
    }
  }

  component TransferRow: Item {
    id: transferRow

    property var transfer: null
    readonly property bool active: root.isTransferActive(transfer)
    readonly property real progress: root.transferProgress(transfer)
    readonly property bool failed: transfer && String(transfer.state || "") === "failed"
    // Only the first active transfer answers x; it shows the key.
    readonly property bool keyed: transfer && root.activeTransfer && root.activeTransfer.id === transfer.id

    implicitHeight: transferBody.implicitHeight + Style.space(8)

    Column {
      id: transferBody
      anchors.left: parent.left
      anchors.right: parent.right
      anchors.verticalCenter: parent.verticalCenter
      spacing: Style.space(4)

      RowLayout {
        width: parent.width
        spacing: Style.space(8)

        Text {
          Layout.preferredWidth: Style.space(18)
          text: transferRow.transfer && String(transferRow.transfer.direction || "") === "incoming" ? "󰁅" : "󰁝"
          color: transferRow.failed ? root.urgent : (transferRow.active ? root.foreground : root.dim)
          font.family: root.fontFamily
          font.pixelSize: Style.font.body
        }

        ColumnLayout {
          Layout.fillWidth: true
          spacing: 0

          Text {
            Layout.fillWidth: true
            text: root.transferTitle(transferRow.transfer)
            color: root.foreground
            font.family: root.fontFamily
            font.pixelSize: Style.font.body
            elide: Text.ElideMiddle
            textFormat: Text.PlainText
          }

          Text {
            Layout.fillWidth: true
            text: root.transferMeta(transferRow.transfer)
            color: root.muted
            font.family: root.fontFamily
            font.pixelSize: Style.font.caption
            elide: Text.ElideRight
            textFormat: Text.PlainText
          }
        }

        Text {
          text: transferRow.transfer && String(transferRow.transfer.direction || "") === "incoming" && root.isTextMessage(transferRow.transfer)
            ? "COPIED"
            : root.stateLabel(transferRow.transfer ? transferRow.transfer.state : "")
          color: transferRow.failed ? root.urgent : (transferRow.active ? root.foreground : root.dim)
          font.family: root.fontFamily
          font.pixelSize: Style.font.caption
          font.bold: true
          font.letterSpacing: 0.6
        }

        Text {
          visible: transferRow.keyed
          text: "x"
          color: root.muted
          font.family: root.fontFamily
          font.pixelSize: Style.font.caption
        }

        PanelActionButton {
          visible: transferRow.active
          iconText: "󰜺"
          tooltipText: transferRow.keyed ? "Cancel transfer  (x)" : "Cancel transfer"
          foreground: root.foreground
          hoverColor: root.urgent
          fontFamily: root.fontFamily
          enabled: root.localsend && !root.localsend.busy && transferRow.transfer && String(transferRow.transfer.state || "") !== "cancelling"
          onClicked: if (transferRow.transfer) root.localsend.cancelTransfer(transferRow.transfer.id)
        }
      }

      Rectangle {
        // Only while it moves: a finished transfer says so in its label.
        visible: transferRow.active
        width: parent.width
        height: Style.space(3)
        radius: height / 2
        color: Qt.rgba(root.foreground.r, root.foreground.g, root.foreground.b, 0.18)

        Rectangle {
          width: parent.width * transferRow.progress
          height: parent.height
          radius: parent.radius
          color: transferRow.failed ? root.urgent : root.foreground
          Behavior on width { NumberAnimation { duration: Style.duration(140); easing.type: Easing.OutCubic } }
        }
      }
    }
  }
}
