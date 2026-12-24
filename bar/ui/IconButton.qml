import QtQuick

// Small round icon button. Mouse only: never takes keyboard focus.
Item {
  id: btn
  required property var theme
  property string glyph: ""
  property color tint: theme.subtext
  property bool on: false
  property bool danger: false
  signal clicked()

  implicitWidth: 28
  implicitHeight: 28
  activeFocusOnTab: false

  Rectangle {
    anchors.fill: parent
    radius: width / 2
    color: btn.danger && mouse.containsMouse ? btn.theme.alpha(btn.theme.urgent, 0.18)
         : btn.on ? btn.theme.alpha(btn.theme.accent, mouse.containsMouse ? 0.26 : 0.16)
         : btn.theme.alpha(btn.theme.text, mouse.containsMouse ? 0.10 : 0.0)
    Behavior on color { ColorAnimation { duration: 120 } }
  }

  Text {
    anchors.centerIn: parent
    textFormat: Text.PlainText
    text: btn.glyph
    font.family: btn.theme.fontFamily
    font.pixelSize: 15
    color: btn.danger && mouse.containsMouse ? btn.theme.urgent : btn.on ? btn.theme.accent : btn.tint
  }

  MouseArea {
    id: mouse
    anchors.fill: parent
    hoverEnabled: true
    cursorShape: Qt.PointingHandCursor
    acceptedButtons: Qt.LeftButton
    onClicked: btn.clicked()
  }
}
