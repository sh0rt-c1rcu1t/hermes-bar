import QtQuick
import QtQuick.Shapes

// State orb: reacts to mic level while listening, spins while thinking/acting,
// shows a pause mark when paused and a still dot otherwise. Nothing animates
// unless the mode needs it or a new level arrives.
Item {
  id: orb
  required property var theme
  property string mode: "idle"
  property real level: 0
  property bool mic: false
  property bool live: true            // window shown; stops the spinner when hidden

  implicitWidth: 28
  implicitHeight: 28

  readonly property bool spinning: live && (mode === "thinking" || mode === "acting")
  readonly property color tint: mode === "paused" || mode === "confirm" ? theme.warning
                              : mode === "idle" ? (mic ? theme.accent : theme.dim)
                              : theme.accent

  Rectangle {
    id: halo
    anchors.centerIn: parent
    width: 28; height: 28; radius: 14
    color: orb.theme.alpha(orb.tint, orb.mode === "listening" ? 0.14 + orb.level * 0.22 : 0.12)
    scale: orb.mode === "listening" ? 0.9 + orb.level * 0.14 : 1
    Behavior on scale { NumberAnimation { duration: 90; easing.type: Easing.OutCubic } }
    Behavior on color { ColorAnimation { duration: 160 } }
  }

  // listening: five level bars
  Row {
    anchors.centerIn: parent
    spacing: 2
    visible: orb.mode === "listening"
    Repeater {
      model: [0.55, 0.85, 1.0, 0.8, 0.5]
      Rectangle {
        required property var modelData
        anchors.verticalCenter: parent.verticalCenter
        width: 2.5
        radius: 1.25
        height: 3 + 13 * Math.min(1, orb.level * 1.6 * modelData)
        color: orb.tint
        Behavior on height { NumberAnimation { duration: 80; easing.type: Easing.OutCubic } }
      }
    }
  }

  // thinking / acting: rotating arc
  Shape {
    id: spinner
    anchors.centerIn: parent
    width: 20; height: 20
    visible: orb.mode === "thinking" || orb.mode === "acting"
    preferredRendererType: Shape.CurveRenderer
    ShapePath {
      strokeColor: orb.tint
      strokeWidth: 2.2
      fillColor: "transparent"
      capStyle: ShapePath.RoundCap
      PathAngleArc {
        centerX: 10; centerY: 10; radiusX: 8; radiusY: 8
        startAngle: 0
        sweepAngle: orb.mode === "acting" ? 250 : 110
      }
    }
    RotationAnimator on rotation {
      from: 0; to: 360
      duration: orb.mode === "acting" ? 800 : 1300
      loops: Animation.Infinite
      running: orb.spinning
    }
  }
  Rectangle {
    anchors.centerIn: parent
    visible: orb.mode === "thinking" || orb.mode === "acting"
    width: 4; height: 4; radius: 2
    color: orb.tint
  }

  // paused: two bars
  Row {
    anchors.centerIn: parent
    spacing: 3
    visible: orb.mode === "paused"
    Rectangle { width: 3; height: 10; radius: 1.5; color: orb.tint }
    Rectangle { width: 3; height: 10; radius: 1.5; color: orb.tint }
  }

  // idle / confirm: dot
  Rectangle {
    anchors.centerIn: parent
    visible: orb.mode === "idle" || orb.mode === "confirm"
    width: orb.mode === "confirm" ? 9 : 8
    height: width; radius: width / 2
    color: orb.tint
  }
}
