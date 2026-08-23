import QtQuick
import qs.Commons
import qs.Ui

Button {
  id: root

  property string repository: ""
  property string providerIcon: ""
  property string branch: ""
  property string statusText: ""
  property color statusColor: foreground
  readonly property real providerIconWidth: root.fontSize * 1.75

  text: ""
  leftAlign: true
  bordered: true
  implicitHeight: runContent.implicitHeight + verticalPadding * 2 + Style.normalBorderWidth * 2

  Column {
    id: runContent
    anchors.left: parent.left
    anchors.right: parent.right
    anchors.verticalCenter: parent.verticalCenter
    anchors.leftMargin: root.horizontalPadding + Style.normalBorderWidth
    anchors.rightMargin: root.horizontalPadding + Style.normalBorderWidth
    spacing: Style.spacing.xs

    Row {
      width: parent.width
      spacing: Style.spacing.xs

      Text {
        width: root.providerIconWidth
        text: root.providerIcon
        color: root.foreground
        font.family: root.fontFamily
        font.pixelSize: root.fontSize
        horizontalAlignment: Text.AlignLeft
        maximumLineCount: 1
      }

      Text {
        width: parent.width - root.providerIconWidth - parent.spacing
        text: root.repository
        color: root.foreground
        font.family: root.fontFamily
        font.pixelSize: root.fontSize
        font.bold: true
        elide: Text.ElideLeft
        maximumLineCount: 1
      }
    }

    Text {
      visible: root.branch !== ""
      width: parent.width
      text: "Branch  ·  " + root.branch
      color: Qt.darker(root.foreground, 1.3)
      font.family: root.fontFamily
      font.pixelSize: Style.font.bodySmall
      elide: Text.ElideLeft
      maximumLineCount: 1
    }

    Text {
      width: parent.width
      text: root.statusText
      color: root.statusColor
      font.family: root.fontFamily
      font.pixelSize: root.fontSize
      elide: Text.ElideRight
      maximumLineCount: 1
    }
  }
}
