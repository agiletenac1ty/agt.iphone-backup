import QtQuick
import qs.Commons
import qs.Commons as Commons

Text {
  property color foreground: Commons.Color.popups.text
  property real pixelSize: Style.font.body
  property bool bold: false
  property bool dim: false

  textFormat: Text.PlainText
  color: dim ? Qt.darker(foreground, 1.45) : foreground
  font.family: Style.font.family
  font.pixelSize: pixelSize
  font.bold: bold
  wrapMode: Text.WordWrap
}
