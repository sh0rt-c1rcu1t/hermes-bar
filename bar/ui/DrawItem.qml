import QtQuick
import QtQuick.Shapes

// One annotation on the overlay: circle | box | arrow | text.
// Coordinates arrive global; ox/oy shift them into this output.
Item {
  id: d
  required property var spec
  required property var theme
  property real ox: 0
  property real oy: 0
  property real areaW: 1920
  property real areaH: 1080
  width: areaW
  height: areaH

  readonly property string kind: spec.kind
  readonly property color tint: spec.color
  readonly property real lx: spec.x - ox
  readonly property real ly: spec.y - oy
  readonly property real stroke: 3

  // entrance progress 0 -> 1
  property real t: 0
  NumberAnimation on t { from: 0; to: 1; duration: 260; easing.type: Easing.OutCubic; running: true }

  // ---------- box ----------
  Rectangle {
    visible: d.kind === "box"
    x: d.lx - 4; y: d.ly - 4
    width: d.spec.w + 8; height: d.spec.h + 8
    radius: 10
    color: d.theme.alpha(d.tint, 0.07)
    border.width: d.stroke
    border.color: d.tint
    opacity: d.t
    scale: 0.96 + 0.04 * d.t
  }

  // ---------- circle (ellipse, drawn in) ----------
  Shape {
    visible: d.kind === "circle"
    x: d.lx - 6; y: d.ly - 6
    width: d.spec.w + 12; height: d.spec.h + 12
    preferredRendererType: Shape.CurveRenderer
    ShapePath {
      strokeColor: d.tint
      strokeWidth: d.stroke
      fillColor: d.theme.alpha(d.tint, 0.06 * d.t)
      capStyle: ShapePath.RoundCap
      PathAngleArc {
        centerX: (d.spec.w + 12) / 2
        centerY: (d.spec.h + 12) / 2
        radiusX: d.spec.w / 2 + 4
        radiusY: d.spec.h / 2 + 4
        startAngle: -120
        sweepAngle: 360 * d.t
      }
    }
  }

  // ---------- arrow: points AT (x, y); tail comes from the screen centre side ----------
  readonly property real _dx: {
    var vx = areaW / 2 - lx, vy = areaH / 2 - ly
    var n = Math.sqrt(vx * vx + vy * vy)
    return n < 1 ? -0.7071 : vx / n
  }
  readonly property real _dy: {
    var vx = areaW / 2 - lx, vy = areaH / 2 - ly
    var n = Math.sqrt(vx * vx + vy * vy)
    return n < 1 ? -0.7071 : vy / n
  }
  readonly property real arrowLen: 90
  Shape {
    id: arrow
    visible: d.kind === "arrow"
    anchors.fill: parent
    preferredRendererType: Shape.CurveRenderer
    opacity: d.t
    // tip slides in the last few pixels
    readonly property real gap: 10 + 14 * (1 - d.t)
    readonly property real tipX: d.lx + d._dx * gap
    readonly property real tipY: d.ly + d._dy * gap
    readonly property real tailX: tipX + d._dx * d.arrowLen
    readonly property real tailY: tipY + d._dy * d.arrowLen
    // head wings
    readonly property real hx: d._dx * 16
    readonly property real hy: d._dy * 16
    ShapePath {
      strokeColor: d.tint
      strokeWidth: d.stroke + 0.5
      fillColor: "transparent"
      capStyle: ShapePath.RoundCap
      joinStyle: ShapePath.RoundJoin
      startX: arrow.tailX; startY: arrow.tailY
      PathLine { x: arrow.tipX; y: arrow.tipY }
    }
    ShapePath {
      strokeColor: d.tint
      strokeWidth: d.stroke + 0.5
      fillColor: "transparent"
      capStyle: ShapePath.RoundCap
      joinStyle: ShapePath.RoundJoin
      startX: arrow.tipX + arrow.hx * 0.866 - arrow.hy * 0.5
      startY: arrow.tipY + arrow.hy * 0.866 + arrow.hx * 0.5
      PathLine { x: arrow.tipX; y: arrow.tipY }
      PathLine {
        x: arrow.tipX + arrow.hx * 0.866 + arrow.hy * 0.5
        y: arrow.tipY + arrow.hy * 0.866 - arrow.hx * 0.5
      }
    }
  }

  // ---------- text label near (x, y), kept on screen ----------
  Rectangle {
    visible: d.kind === "text" && d.spec.text.length > 0
    width: Math.min(420, label.implicitWidth + 20)
    height: label.implicitHeight + 12
    x: Math.max(4, Math.min(d.areaW - width - 4, d.lx + 12))
    y: Math.max(4, Math.min(d.areaH - height - 4, d.ly + 12))
    radius: 8
    color: d.theme.alpha(d.theme.background, 0.92)
    border.width: 1.5
    border.color: d.tint
    opacity: d.t
    scale: 0.96 + 0.04 * d.t
    Text {
      id: label
      anchors.centerIn: parent
      width: Math.min(implicitWidth, 400)
      textFormat: Text.PlainText
      text: d.spec.text
      elide: Text.ElideRight
      maximumLineCount: 2
      wrapMode: Text.Wrap
      font.family: d.theme.fontFamily
      font.pixelSize: 13
      color: d.theme.text
    }
  }
}
