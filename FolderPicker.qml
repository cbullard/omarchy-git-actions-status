import QtQuick
import QtQuick.Controls
import QtQuick.Dialogs

ApplicationWindow {
  id: root

  width: 1
  height: 1
  visible: false

  Component.onCompleted: folderDialog.open()

  FolderDialog {
    id: folderDialog

    title: "Choose project folder"

    onAccepted: {
      console.log("GAS_FOLDER_SELECTED=" + selectedFolder)
      Qt.quit()
    }
    onRejected: Qt.quit()
  }
}
