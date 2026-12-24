import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Wayland

// The floating pill / card. A fixed-size, transparent layer surface; only the
// visible pill/card (and the model menu while open) accepts pointer input.
// Keyboard focus is None unless the user clicked the text field.
PanelWindow {
  id: win
  required property var app
  required property var theme

  readonly property int pillH: 44
  readonly property int barW: 620
  readonly property int cardMax: 260

  screen: {
    var want = String(Quickshell.env("HERMES_BAR_OUTPUT") || "")
    var s = Quickshell.screens
    for (var i = 0; i < s.length; i++) if (s[i].name === want) return s[i]
    return s.length > 0 ? s[0] : null
  }

  WlrLayershell.namespace: "hermes-bar"
  WlrLayershell.layer: WlrLayer.Overlay
  // Focus strategy while typing (HERMES_BAR_FOCUS):
  //   ondemand  OnDemand from the click on; clicking another window takes focus back.
  //   grab      Exclusive until our field has focus, then OnDemand (if OnDemand alone
  //             does not hand focus over after the click).
  //   exclusive (default; the only one Hyprland hands the keyboard to) Exclusive while typing.
  //             Enter, Escape, or 30 s without a key release it.
  readonly property string focusStrategy: {
    var v = String(Quickshell.env("HERMES_BAR_FOCUS") || "exclusive").toLowerCase()
    return ["ondemand", "grab", "exclusive"].indexOf(v) >= 0 ? v : "exclusive"
  }
  WlrLayershell.keyboardFocus: !app.typing ? WlrKeyboardFocus.None
    : focusStrategy === "exclusive" || (focusStrategy === "grab" && !gotFocus) ? WlrKeyboardFocus.Exclusive
    : WlrKeyboardFocus.OnDemand
  exclusionMode: ExclusionMode.Normal   // zone 0: placed below the Omarchy bar's zone
  exclusiveZone: 0
  anchors.top: true
  margins.top: 12
  implicitWidth: barW + 40
  implicitHeight: pillH + cardMax + 80
  color: "transparent"
  visible: app.shown || surface.opacity > 0.01

  mask: Region {
    item: surface
    radius: Math.round(surface.radius)
    Region { item: win.menuOpen ? menuBox : null }
  }

  // ---------------- local UI state ----------------
  property bool menuOpen: false
  property bool gotFocus: false
  readonly property bool hovered: surfaceHover.hovered || menuHover.hovered
  readonly property bool confirmActive: app.confirmId.length > 0
  readonly property bool hasError: app.errorText.length > 0
  readonly property bool hasReply: app.reply.length > 0
  readonly property bool expanded: app.shown && (confirmActive || hasError || hasReply)

  function beginTyping() {
    if (app.typing) return
    menuOpen = false
    gotFocus = false
    app.typing = true
    app.send({ t: "typing", on: true })
    input.forceActiveFocus()
    focusGuard.restart()
  }
  function endTyping() {
    if (!app.typing) return
    app.typing = false
    gotFocus = false
    focusGuard.stop()
    input.focus = false
    input.deselect()
    app.send({ t: "typing", on: false })
  }
  function submit() {
    var t = input.text.trim()
    if (t.length > 0) app.send({ t: "submit", text: t.substring(0, 4000) })
    input.text = ""
    endTyping()
  }

  Connections {
    target: win.app
    function onShownChanged() { if (!win.app.shown) { win.endTyping(); win.menuOpen = false } }
    function onModeChanged() { if (win.app.mode !== "listening" && win.app.mode !== "idle") win.menuOpen = false }
  }

  // The field must not hold the keyboard for ever. (HyprlandFocusGrab, to release on a click elsewhere, drops focus at once.)
  Timer { id: typingIdle; interval: 30000; running: win.app.typing; onTriggered: win.endTyping() }

  // If the compositor never hands us focus, don't stay in typing mode.
  Timer { id: focusGuard; interval: 1500; onTriggered: if (win.app.typing && !win.gotFocus) win.endTyping() }

  // Reply and error fade ~12 s after done, unless hovered.
  Timer {
    interval: 12000
    running: win.app.shown && win.hasReply && win.app.replyDone && !win.hovered
    onTriggered: { win.app.reply = ""; win.app.replyDone = false }
  }
  Timer {
    interval: 12000
    running: win.app.shown && win.hasError && !win.hovered
    onTriggered: win.app.errorText = ""
  }
  Timer { id: menuCloser; interval: 700; onTriggered: if (!win.hovered || !menuHover.hovered && !modelHover.hovered) win.menuOpen = false }

  // ---------------- the surface ----------------
  Rectangle {
    id: surface
    width: win.barW
    x: Math.round((win.width - width) / 2)
    y: 2
    height: win.pillH + (win.expanded ? Math.min(win.cardMax, card.implicitHeight) + 12 : 0)
    radius: win.expanded ? 18 : win.pillH / 2
    color: win.theme.alpha(win.theme.background, 0.93)
    border.width: 1
    border.color: win.confirmActive ? win.theme.alpha(win.theme.warning, 0.6)
                : win.hasError ? win.theme.alpha(win.theme.urgent, 0.55)
                : win.app.typing ? win.theme.alpha(win.theme.accent, 0.7)
                : win.theme.alpha(win.theme.accent, 0.28)
    clip: true
    opacity: win.app.shown ? 1 : 0
    scale: win.app.shown ? 1 : 0.97
    transformOrigin: Item.Top

    Behavior on height { NumberAnimation { duration: 200; easing.type: Easing.OutCubic } }
    Behavior on radius { NumberAnimation { duration: 180; easing.type: Easing.OutCubic } }
    Behavior on opacity { NumberAnimation { duration: win.app.shown ? 180 : 120; easing.type: Easing.OutCubic } }
    Behavior on scale { NumberAnimation { duration: win.app.shown ? 180 : 120; easing.type: Easing.OutCubic } }
    Behavior on border.color { ColorAnimation { duration: 160 } }

    HoverHandler { id: surfaceHover }

    // ---------- pill row ----------
    RowLayout {
      id: row
      x: 8; y: 0
      width: parent.width - 16
      height: win.pillH
      spacing: 4

      Orb {
        theme: win.theme
        mode: win.app.mode
        level: win.app.level
        mic: win.app.mic
        live: win.visible && win.app.shown
        Layout.alignment: Qt.AlignVCenter
        Layout.leftMargin: 2
        Layout.rightMargin: 4
      }

      Item {
        id: lineBox
        Layout.fillWidth: true
        Layout.preferredHeight: 30
        clip: true

        readonly property string lineText: {
          var a = win.app
          if (a.mode === "listening") return a.heard.length ? a.heard : "Listening\u2026"
          if (a.mode === "confirm") return a.status.length ? a.status : "Waiting for your OK"
          if (a.mode === "paused") return a.status.length ? "Paused \u00b7 " + a.status : "Paused"
          if (a.mode === "thinking") return a.status.length ? a.status : "Thinking\u2026"
          if (a.mode === "acting") return a.status.length ? a.status : "Working\u2026"
          return ""
        }
        readonly property bool isTranscript: win.app.mode === "listening" && win.app.heard.length > 0

        Rectangle {
          anchors.fill: parent
          radius: 8
          color: win.app.typing ? win.theme.alpha(win.theme.text, 0.06)
               : lineMouse.containsMouse ? win.theme.alpha(win.theme.text, 0.04) : "transparent"
        }

        Text {
          id: lineLabel
          anchors.fill: parent
          anchors.leftMargin: 8
          anchors.rightMargin: 8
          verticalAlignment: Text.AlignVCenter
          visible: !win.app.typing
          textFormat: Text.PlainText
          maximumLineCount: 1
          text: lineBox.lineText.length ? lineBox.lineText.replace(/\s+/g, " ") : "Tell Hermes what to do\u2026"
          elide: lineBox.isTranscript ? Text.ElideLeft : Text.ElideRight
          font.family: win.theme.fontFamily
          font.pixelSize: 13
          font.italic: lineBox.isTranscript && !win.app.heardFinal
          color: lineBox.lineText.length === 0 ? win.theme.dim
               : lineBox.isTranscript ? win.theme.text
               : win.app.mode === "paused" ? win.theme.warning
               : win.theme.subtext
        }

        TextInput {
          id: input
          anchors.fill: parent
          anchors.leftMargin: 8
          anchors.rightMargin: 8
          verticalAlignment: TextInput.AlignVCenter
          visible: win.app.typing
          enabled: win.app.typing
          activeFocusOnPress: win.app.typing
          clip: true
          maximumLength: 4000
          onTextEdited: typingIdle.restart()
          selectByMouse: true
          color: win.theme.text
          selectionColor: win.theme.alpha(win.theme.accent, 0.4)
          selectedTextColor: win.theme.text
          font.family: win.theme.fontFamily
          font.pixelSize: 13
          Keys.onEscapePressed: event => { event.accepted = true; win.endTyping() }
          Keys.onReturnPressed: event => { event.accepted = true; win.submit() }
          Keys.onEnterPressed: event => { event.accepted = true; win.submit() }
          onActiveFocusChanged: {
            if (activeFocus) { win.gotFocus = true; focusGuard.stop() }
            else if (win.app.typing && win.gotFocus) win.endTyping()   // clicked elsewhere
          }
          Text {
            anchors.fill: parent
            verticalAlignment: Text.AlignVCenter
            visible: input.text.length === 0
            textFormat: Text.PlainText
            text: "Tell Hermes what to do\u2026"
            font: input.font
            color: win.theme.dim
          }
        }

        MouseArea {
          id: lineMouse
          anchors.fill: parent
          enabled: !win.app.typing
          hoverEnabled: true
          cursorShape: Qt.IBeamCursor
          onClicked: win.beginTyping()
        }
      }

      // Stop: visible whenever busy
      Rectangle {
        id: stopBtn
        visible: win.app.busy
        Layout.preferredHeight: 28
        Layout.preferredWidth: stopRow.implicitWidth + 20
        Layout.alignment: Qt.AlignVCenter
        radius: 14
        color: win.theme.alpha(win.theme.urgent, stopMouse.containsMouse ? 0.32 : 0.2)
        border.width: 1
        border.color: win.theme.alpha(win.theme.urgent, 0.55)
        Row {
          id: stopRow
          anchors.centerIn: parent
          spacing: 6
          Rectangle { width: 9; height: 9; radius: 2; color: win.theme.urgent; anchors.verticalCenter: parent.verticalCenter }
          Text {
            textFormat: Text.PlainText
            text: "Stop"
            font.family: win.theme.fontFamily
            font.pixelSize: 12
            font.bold: true
            color: win.theme.urgent
          }
        }
        MouseArea {
          id: stopMouse
          anchors.fill: parent
          hoverEnabled: true
          cursorShape: Qt.PointingHandCursor
          onClicked: win.app.send({ t: "stop" })
        }
      }

      IconButton {
        theme: win.theme
        glyph: win.app.mic ? "\u{F036C}" : "\u{F036D}"
        on: win.app.mic
        tint: win.theme.dim
        Layout.alignment: Qt.AlignVCenter
        onClicked: win.app.send({ t: "mic", on: !win.app.mic })
      }
      IconButton {
        theme: win.theme
        glyph: win.app.speak ? "\u{F057E}" : "\u{F0581}"
        on: win.app.speak
        tint: win.theme.dim
        Layout.alignment: Qt.AlignVCenter
        onClicked: win.app.send({ t: "speak", on: !win.app.speak })
      }

      // Model name -> menu
      Rectangle {
        id: modelBtn
        visible: win.app.modelLabel.length > 0
        Layout.preferredHeight: 28
        Layout.preferredWidth: Math.min(150, modelRow.implicitWidth + 16)
        Layout.alignment: Qt.AlignVCenter
        radius: 14
        color: win.menuOpen ? win.theme.alpha(win.theme.accent, 0.16)
             : modelMouse.containsMouse ? win.theme.alpha(win.theme.text, 0.08) : "transparent"
        HoverHandler { id: modelHover; onHoveredChanged: if (!hovered) menuCloser.restart() }
        Row {
          id: modelRow
          anchors.centerIn: parent
          spacing: 4
          Text {
            textFormat: Text.PlainText
            text: win.app.modelLabel
            width: Math.min(implicitWidth, 112)
            elide: Text.ElideRight
            font.family: win.theme.fontFamily
            font.pixelSize: 12
            color: win.menuOpen ? win.theme.accent : win.theme.subtext
          }
          Text {
            textFormat: Text.PlainText
            text: "\u{F0140}"
            font.family: win.theme.fontFamily
            font.pixelSize: 12
            color: win.theme.dim
            rotation: win.menuOpen ? 180 : 0
            Behavior on rotation { NumberAnimation { duration: 160; easing.type: Easing.OutCubic } }
          }
        }
        MouseArea {
          id: modelMouse
          anchors.fill: parent
          hoverEnabled: true
          cursorShape: Qt.PointingHandCursor
          onClicked: win.menuOpen = !win.menuOpen && win.app.models.length > 0
        }
      }

      IconButton {
        theme: win.theme
        glyph: "\u{F0156}"
        tint: win.theme.dim
        danger: true
        Layout.alignment: Qt.AlignVCenter
        onClicked: { win.endTyping(); win.app.send({ t: "close" }) }
      }
    }

    // ---------- card body ----------
    Column {
      id: card
      x: 18
      y: win.pillH
      width: parent.width - 36
      spacing: 10
      opacity: win.expanded ? 1 : 0
      Behavior on opacity { NumberAnimation { duration: 160; easing.type: Easing.OutCubic } }

      Rectangle { width: parent.width; height: 1; color: win.theme.alpha(win.theme.text, 0.08) }

      // confirm
      Column {
        visible: win.confirmActive
        width: parent.width
        spacing: 10
        Text {
          width: parent.width
          textFormat: Text.PlainText
          text: win.app.confirmText
          wrapMode: Text.Wrap
          maximumLineCount: 6
          elide: Text.ElideRight
          font.family: win.theme.fontFamily
          font.pixelSize: 13
          color: win.theme.text
        }
        Row {
          anchors.right: parent.right
          spacing: 8
          // No / Yes are mouse-only (no focus, no key handling): Enter never confirms.
          Rectangle {
            width: Math.max(72, noText.implicitWidth + 28); height: 30; radius: 15
            color: win.theme.alpha(win.theme.text, noMouse.containsMouse ? 0.14 : 0.07)
            border.width: 1; border.color: win.theme.alpha(win.theme.text, 0.18)
            Text { id: noText; anchors.centerIn: parent; textFormat: Text.PlainText; text: win.app.confirmNo
                   font.family: win.theme.fontFamily; font.pixelSize: 12; color: win.theme.text }
            MouseArea { id: noMouse; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor
              onClicked: { win.app.send({ t: "confirm", id: win.app.confirmId, ok: false }); win.app.confirmId = "" } }
          }
          Rectangle {
            width: Math.max(72, yesText.implicitWidth + 28); height: 30; radius: 15
            color: win.theme.alpha(win.theme.accent, yesMouse.containsMouse ? 1.0 : 0.85)
            Text { id: yesText; anchors.centerIn: parent; textFormat: Text.PlainText; text: win.app.confirmYes
                   font.family: win.theme.fontFamily; font.pixelSize: 12; font.bold: true; color: win.theme.background }
            MouseArea { id: yesMouse; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor
              acceptedButtons: Qt.LeftButton
              onClicked: { win.app.send({ t: "confirm", id: win.app.confirmId, ok: true }); win.app.confirmId = "" } }
          }
        }
      }

      // error
      Row {
        visible: win.hasError
        width: parent.width
        spacing: 8
        Text { id: errGlyph; textFormat: Text.PlainText; text: "\u{F0028}"; font.family: win.theme.fontFamily
               font.pixelSize: 14; color: win.theme.urgent }
        Text {
          width: parent.width - errGlyph.width - 8
          textFormat: Text.PlainText
          text: win.app.errorText
          wrapMode: Text.Wrap
          maximumLineCount: 4
          elide: Text.ElideRight
          font.family: win.theme.fontFamily
          font.pixelSize: 13
          color: win.theme.urgent
        }
      }

      // reply
      Item {
        id: replyBox
        visible: win.hasReply
        width: parent.width
        readonly property real room: win.cardMax - 24
             - (win.confirmActive ? 110 : 0) - (win.hasError ? 40 : 0)
        height: Math.max(40, Math.min(replyText.implicitHeight, room))

        Flickable {
          id: flick
          anchors.fill: parent
          contentWidth: width
          contentHeight: replyText.implicitHeight
          clip: true
          boundsBehavior: Flickable.StopAtBounds
          interactive: contentHeight > height
          property bool follow: true
          onMovementEnded: follow = contentY >= contentHeight - height - 4
          onContentHeightChanged: if (follow) contentY = Math.max(0, contentHeight - height)

          Text {
            id: replyText
            width: flick.width - 8
            textFormat: Text.PlainText
            text: win.app.reply
            wrapMode: Text.Wrap
            lineHeight: 1.15
            font.family: win.theme.fontFamily
            font.pixelSize: 13
            color: win.theme.text
          }
        }
        // slim scroll indicator
        Rectangle {
          visible: flick.contentHeight > flick.height
          anchors.right: parent.right
          width: 3; radius: 1.5
          color: win.theme.alpha(win.theme.text, 0.25)
          height: Math.max(16, flick.height * flick.height / Math.max(1, flick.contentHeight))
          y: (flick.height - height) * (flick.contentY / Math.max(1, flick.contentHeight - flick.height))
        }
      }
      Item { width: 1; height: 2 }
    }
  }

  // ---------------- model menu ----------------
  Rectangle {
    id: menuBox
    visible: win.menuOpen && win.app.shown
    width: 220
    height: menuCol.implicitHeight + 12
    x: {
      var p = modelBtn.mapToItem(win.contentItem, modelBtn.width, 0)
      return Math.round(Math.min(win.width - width - 4, p.x - width))
    }
    y: surface.y + win.pillH + 4
    z: 10
    radius: 12
    color: win.theme.alpha(win.theme.raised, 0.98)
    border.width: 1
    border.color: win.theme.alpha(win.theme.accent, 0.35)
    opacity: visible ? 1 : 0
    Behavior on opacity { NumberAnimation { duration: 140; easing.type: Easing.OutCubic } }
    HoverHandler { id: menuHover; onHoveredChanged: if (!hovered) menuCloser.restart() }

    Column {
      id: menuCol
      x: 6; y: 6
      width: parent.width - 12
      Repeater {
        model: win.app.models
        Rectangle {
          required property var modelData
          width: menuCol.width
          height: 30
          radius: 8
          color: itemMouse.containsMouse ? win.theme.alpha(win.theme.text, 0.08) : "transparent"
          Text {
            anchors.verticalCenter: parent.verticalCenter
            x: 10
            width: parent.width - 34
            elide: Text.ElideRight
            textFormat: Text.PlainText
            text: modelData.label
            font.family: win.theme.fontFamily
            font.pixelSize: 12
            color: modelData.id === win.app.currentModel ? win.theme.accent : win.theme.text
          }
          Text {
            anchors.verticalCenter: parent.verticalCenter
            anchors.right: parent.right
            anchors.rightMargin: 10
            visible: modelData.id === win.app.currentModel
            textFormat: Text.PlainText
            text: "\u{F012C}"
            font.family: win.theme.fontFamily
            font.pixelSize: 12
            color: win.theme.accent
          }
          MouseArea {
            id: itemMouse
            anchors.fill: parent
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            onClicked: {
              win.app.send({ t: "model", id: modelData.id })
              win.app.currentModel = modelData.id
              win.menuOpen = false
            }
          }
        }
      }
    }
  }
}
