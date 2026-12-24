import QtQuick
import QtQuick.Shapes
import Quickshell
import Quickshell.Wayland

// Full-screen, fully click-through drawing layer (one per output). Mapped only
// while something is drawn or a click pulse is playing.
PanelWindow {
  id: ov
  required property var app
  required property var theme

  WlrLayershell.namespace: "hermes-bar-overlay"
  WlrLayershell.layer: WlrLayer.Overlay
  WlrLayershell.keyboardFocus: WlrKeyboardFocus.None
  exclusionMode: ExclusionMode.Ignore
  anchors { top: true; bottom: true; left: true; right: true }
  color: "transparent"
  mask: Region {}
  visible: !!app && app.linked && (shownItems.length > 0 || pulseModel.count > 0)

  readonly property real ox: screen ? screen.x : 0
  readonly property real oy: screen ? screen.y : 0

  property var shownItems: []
  property bool fading: false

  Connections {
    target: ov.app
    function onDrawSerialChanged() {
      ov.fading = false
      fadeTimer.stop()
      ov.shownItems = ov.app.drawItems
      ttlTimer.interval = Math.round(ov.app.drawTtl * 1000)
      ttlTimer.restart()
    }
    function onClearDrawing() { ttlTimer.stop(); ov.startFade() }
    function onPulse(x, y, c) {
      if (pulseModel.count >= 8) pulseModel.remove(0)
      pulseModel.append({ px: x - ov.ox, py: y - ov.oy, pc: String(c) })
    }
  }

  function startFade() {
    if (shownItems.length === 0) return
    fading = true
    fadeTimer.restart()
  }

  Timer { id: ttlTimer; onTriggered: ov.startFade() }
  Timer { id: fadeTimer; interval: 140; onTriggered: { ov.shownItems = []; ov.fading = false } }

  Item {
    id: layer
    anchors.fill: parent
    opacity: ov.fading ? 0 : 1
    Behavior on opacity { NumberAnimation { duration: 120; easing.type: Easing.OutCubic } }

    Repeater {
      model: ov.shownItems
      DrawItem {
        required property var modelData
        spec: modelData
        theme: ov.theme
        ox: ov.ox
        oy: ov.oy
        areaW: ov.width
        areaH: ov.height
      }
    }
  }

  ListModel { id: pulseModel }

  Repeater {
    model: pulseModel
    Item {
      id: pulse
      required property real px
      required property real py
      required property string pc
      required property int index
      x: px; y: py
      Rectangle {
        id: ring
        anchors.centerIn: parent
        width: 14; height: width; radius: width / 2
        color: "transparent"
        border.width: 2.5
        border.color: pulse.pc
      }
      Rectangle {
        anchors.centerIn: parent
        width: 8; height: 8; radius: 4
        color: pulse.pc
        opacity: ring.opacity
      }
      ParallelAnimation {
        running: true
        NumberAnimation { target: ring; property: "width"; from: 14; to: 52; duration: 650; easing.type: Easing.OutCubic }
        NumberAnimation { target: ring; property: "opacity"; from: 0.95; to: 0; duration: 650; easing.type: Easing.OutCubic }
        onFinished: removeTimer.start()
      }
      Timer {
        id: removeTimer
        interval: 1
        onTriggered: {
          for (var i = 0; i < pulseModel.count; i++) {
            var e = pulseModel.get(i)
            if (e.px === pulse.px && e.py === pulse.py) { pulseModel.remove(i); return }
          }
        }
      }
    }
  }
}
