import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import Quickshell
import qs.Commons
import qs.Commons as Commons
import qs.Ui
import "Model.js" as Model

Panel {
  id: root
  moduleName: "io.github.agiletenac1ty.iphone-backup"
  ipcTarget: "io.github.agiletenac1ty.iphone-backup"
  manageIpc: false

  property var anchorItem: null
  property var hostWidget: null
  property var backup: null
  property var strings: null
  readonly property var barIdentity: hostWidget || root

  property bool fullBackup: true
  property bool encryptBackup: false
  property bool restoreArmed: false
  property string passwordDraft: ""
  property string pathDraft: ""
  property bool pathEditing: false
  property int cursor: 0

  readonly property bool selectedBackupEncrypted: {
    if (!backup) return false
    var chosen = Model.backupForUdid(backup.backups, backup.selectedBackupUdid)
    return chosen ? chosen.encrypted === true : false
  }
  readonly property bool currentBackupEncrypted: backup && backup.currentBackup ? backup.currentBackup.encrypted === true : false
  readonly property bool deviceWillEncrypt: device && device.willEncrypt === true
  readonly property bool passwordVisible: encryptBackup || selectedBackupEncrypted || currentBackupEncrypted
  readonly property string resolvedBackupDir: backup ? String(backup.backupDir || "") : ""
  readonly property bool depsMissing: backup && backup.statusReady && backup.missingPackages && backup.missingPackages.length > 0
  readonly property var orderedBackups: Model.sortBackupsForDevice(backup ? backup.backups : [], device ? device.udid : "")

  onResolvedBackupDirChanged: syncFolderField()

  readonly property color foreground: bar ? bar.foreground : Commons.Color.foreground
  readonly property color dim: Qt.darker(foreground, 1.5)
  readonly property string fontFamily: bar ? bar.fontFamily : Style.font.family
  readonly property var device: backup ? backup.device : null
  readonly property bool jobRunning: backup ? backup.jobRunning : false
  function t(key) {
    return strings ? strings.t(key) : key
  }

  function defaultFolder() {
    if (backup && backup.backupDir) return backup.backupDir
    var configured = backup ? String(backup.configuredDir() || "") : ""
    if (configured !== "") return configured
    return "~/Backups/iPhone"
  }

  function folderField() {
    return panel.loadedContent ? panel.loadedContent.pathField : null
  }

  function syncFolderField() {
    if (pathEditing) return
    pathDraft = defaultFolder()
    var field = folderField()
    if (field) field.text = pathDraft
  }

  function persist(values) {
    if (hostWidget && typeof hostWidget.persistSettings === "function")
      hostWidget.persistSettings(values)
    if (backup) backup.settings = hostWidget ? hostWidget.settings : backup.settings
  }

  function pasteFolder() {
    var pasted = ""
    try {
      pasted = String(Quickshell.clipboardText || "")
    } catch (e) {
      pasted = ""
    }
    var next = Model.normalizeBackupDir(pasted)
    if (next === "") return
    pathEditing = true
    pathDraft = next
    var field = folderField()
    if (field) {
      field.text = next
      field.cursorPosition = next.length
    }
  }

  function commitFolder() {
    pathEditing = false
    var next = Model.normalizeBackupDir(pathDraft)
    if (next === "") next = "~/Backups/iPhone"
    if (!Model.validBackupDir(next)) {
      if (backup) backup.lastError = t("folder.invalid")
      return
    }
    pathDraft = next
    var field = folderField()
    if (field && field.text !== next) field.text = next
    persist({ backupDir: next === "~/Backups/iPhone" ? "" : next })
    if (backup) backup.refresh()
  }

  function setEncryptBackup(on) {
    encryptBackup = on === true
    persist({ encryptBackup: encryptBackup })
  }

  function open() {
    root.controller.show()
    restoreArmed = false
    encryptBackup = backup ? backup.setting("encryptBackup", false) === true : false
    fullBackup = true
    pathEditing = false
    syncFolderField()
    Qt.callLater(root.syncFolderField)
    if (backup) backup.refresh()
  }

  function close() {
    restoreArmed = false
    passwordDraft = ""
    pathEditing = false
    root.controller.hide()
  }

  function toggle() {
    if (root.opened) root.close()
    else root.open()
  }

  function switchPanel(direction) {
    if (root.bar && typeof root.bar.switchPanelFrom === "function")
      return root.bar.switchPanelFrom(root.barIdentity, direction)
    return false
  }

  function subtitle() {
    if (!backup) return t("panel.subtitle.idle")
    if (depsMissing) return t("panel.subtitle.deps")
    if (backup.jobRunning) {
      if (backup.jobKind === "restore") return t("panel.subtitle.restore")
      if (backup.jobKind === "pair") return t("panel.subtitle.pair")
      return t("panel.subtitle.backupPercent").arg(Commons.I18n.formatNumber(Math.round(backup.jobPercent)))
    }
    if (!backup.connected) return t("panel.subtitle.idle")
    if (!backup.paired) return t("panel.subtitle.unpaired")
    return t("panel.subtitle.ready")
  }

  function heroTitle() {
    if (depsMissing) return t("hero.deps")
    if (!device) return t("hero.none")
    if (!device.paired) return t("hero.unpaired")
    return Model.neutralizeMarkup(device.name)
  }

  function startBackup() {
    if (!backup) return
    if (root.encryptBackup && String(root.passwordDraft || "") === "") {
      backup.lastError = t("password.placeholder")
      return
    }
    backup.backup(root.encryptBackup ? root.fullBackup : true, root.encryptBackup ? root.passwordDraft : "", root.encryptBackup)
  }

  function startRestore() {
    restoreArmed = true
  }

  function confirmRestore() {
    restoreArmed = false
    if (selectedBackupEncrypted && String(passwordDraft || "") === "") {
      if (backup) backup.lastError = t("password.placeholder")
      return
    }
    if (backup) backup.restore(passwordDraft)
    passwordDraft = ""
  }

  KeyboardPanel {
    id: panel
    anchorItem: root.anchorItem
    owner: root.barIdentity
    bar: root.bar
    open: root.opened
    centerOnBar: false
    focusTarget: panel.loadedContent
    contentWidth: panel.fittedContentWidth(Style.space(460))
    contentHeight: panel.fittedContentHeight(panel.loadedContentHeight, Style.space(720))

    content: PanelKeyCatcher {
      id: keyCatcher
      property alias pathField: pathField
      property alias passwordField: passwordField
      implicitHeight: column.implicitHeight
      anchors.fill: parent
      blocked: passwordField.activeFocus || pathField.activeFocus
      onCloseRequested: {
        if (confirm.opened) root.restoreArmed = false
        else root.close()
      }
      onTabRequested: function(direction) { root.switchPanel(direction) }
      onMoveRequested: function(dx, dy) {
        if (confirm.opened && dx !== 0) confirm.selectedIndex = confirm.selectedIndex === 0 ? 1 : 0
      }
      onActivateRequested: {
        if (confirm.opened) {
          if (confirm.selectedIndex === 0) root.restoreArmed = false
          else root.confirmRestore()
          return
        }
        if (!backup) return
        if (backup.jobRunning) backup.cancelJob()
        else if (backup.connected && !backup.paired) backup.pair()
        else if (backup.connected && backup.paired) root.startBackup()
      }

      Flickable {
        id: panelScroll
        anchors.fill: parent
        contentWidth: width
        contentHeight: column.implicitHeight
        clip: true
        boundsBehavior: Flickable.StopAtBounds
        interactive: contentHeight > height
        flickableDirection: Flickable.VerticalFlick

      Column {
        id: column
        width: panelScroll.width
        spacing: Style.space(12)

        Item {
          width: parent.width
          height: Math.max(heroIcon.implicitHeight, heroText.implicitHeight)

          PlainText {
            id: heroIcon
            text: backup && backup.jobRunning ? "󰁯" : "󰄜"
            pixelSize: Style.font.display
            foreground: root.foreground
          }

          Column {
            id: heroText
            anchors.left: heroIcon.right
            anchors.leftMargin: Style.space(12)
            anchors.right: parent.right
            spacing: Style.space(2)

            PlainText {
              width: parent.width
              text: root.heroTitle()
              pixelSize: Style.font.subtitle
              bold: true
              foreground: root.foreground
            }
            PlainText {
              width: parent.width
              text: root.subtitle()
              dim: !(backup && backup.jobRunning)
              foreground: backup && backup.jobRunning ? Commons.Color.accent : root.foreground
            }
            PlainText {
              width: parent.width
              visible: device && device.ios
              text: device ? t("device.ios").arg(Model.neutralizeMarkup(device.ios)) : ""
              dim: true
              pixelSize: Style.font.caption
              foreground: root.foreground
            }
          }
        }

        PanelSeparator { foreground: root.foreground }

        Column {
          width: parent.width
          spacing: Style.space(6)
          visible: backup && backup.jobRunning

          PanelSectionHeader {
            text: t("section.progress")
            foreground: root.foreground
          }
          Rectangle {
            width: parent.width
            height: Style.space(8)
            radius: Style.space(4)
            color: Qt.rgba(root.foreground.r, root.foreground.g, root.foreground.b, 0.12)
            Rectangle {
              height: parent.height
              width: parent.width * Math.max(0.02, Math.min(1, (backup ? backup.jobPercent : 0) / 100))
              radius: parent.radius
              color: Commons.Color.accent
            }
          }
          PlainText {
            width: parent.width
            text: backup ? (Commons.I18n.formatNumber(Math.round(backup.jobPercent)) + "%") : ""
            pixelSize: Style.font.subtitle
            bold: true
            foreground: Commons.Color.accent
          }
          PlainText {
            width: parent.width
            pixelSize: Style.font.caption
            foreground: Commons.Color.accent
            text: backup ? Model.neutralizeMarkup(backup.jobMessage || t("status.working")) : ""
          }
          PlainText {
            width: parent.width
            dim: true
            pixelSize: Style.font.caption
            foreground: root.foreground
            text: t("hint.unlock")
          }
        }

        Column {
          width: parent.width
          spacing: Style.space(6)
          visible: root.depsMissing

          PanelSectionHeader {
            text: t("section.deps")
            foreground: root.foreground
          }
          PlainText {
            width: parent.width
            text: t("deps.intro")
            foreground: Commons.Color.urgent
          }
          PlainText {
            width: parent.width
            text: t("deps.need")
            foreground: root.foreground
          }
          PlainText {
            width: parent.width
            text: t("deps.missing").arg(backup ? backup.missingPackages.join(", ") : "")
            foreground: Commons.Color.urgent
          }
          PlainText {
            width: parent.width
            text: t("deps.command").arg(backup ? backup.installCommand : "")
            foreground: root.foreground
          }
          Button {
            visible: backup && backup.installCommand !== ""
            text: backup && backup.installing ? t("deps.installing") : t("deps.install")
            enabled: backup && !backup.installing
            foreground: root.foreground
            onClicked: backup.installMissing()
          }
          PlainText {
            width: parent.width
            dim: true
            pixelSize: Style.font.caption
            foreground: root.foreground
            text: t("deps.terminal")
          }
        }

        PanelSectionHeader {
          text: t("section.folder")
          foreground: root.foreground
        }
        TextField {
          id: pathField
          width: parent.width
          placeholderText: t("folder.placeholder")
          enabled: !root.jobRunning
          selectByMouse: true
          Component.onCompleted: text = root.pathDraft !== "" ? root.pathDraft : root.defaultFolder()
          onTextChanged: root.pathDraft = text
          onActiveFocusChanged: {
            root.pathEditing = activeFocus
            if (activeFocus) selectAll()
          }
          Keys.onPressed: function(event) {
            if (event.matches(StandardKey.Paste) || (event.key === Qt.Key_Insert && (event.modifiers & Qt.ShiftModifier))) {
              root.pasteFolder()
              event.accepted = true
            }
          }
          onAccepted: root.commitFolder()
          onEditingFinished: root.commitFolder()
        }

        PlainText {
          visible: device && device.locked
          width: parent.width
          text: t("device.locked")
          foreground: Commons.Color.urgent
        }

        PanelSectionHeader {
          visible: backup && backup.backups.length > 0
          text: t("section.backups")
          foreground: root.foreground
        }

        PlainText {
          visible: !backup || backup.backups.length === 0
          width: parent.width
          text: t("backup.none")
          dim: true
          foreground: root.foreground
        }

        Column {
          width: parent.width
          spacing: Style.space(6)
          visible: backup && backup.backups.length > 0

          Repeater {
            model: root.orderedBackups

            BorderSurface {
              required property var modelData
              readonly property bool otherDevice: device && String(modelData.udid) !== String(device.udid)
              width: parent.width
              implicitHeight: backupRow.implicitHeight + Style.space(16)
              radius: Style.cornerRadius
              color: backup && backup.selectedBackupUdid === modelData.udid
                ? Style.selectedFillFor(root.foreground, Commons.Color.accent)
                : "transparent"
              borderSpec: Border.controlSpec(
                backup && backup.selectedBackupUdid === modelData.udid ? "selected" : "normal",
                root.foreground,
                Commons.Color.accent
              )

              Column {
                id: backupRow
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.verticalCenter: parent.verticalCenter
                anchors.margins: Style.space(8)
                spacing: Style.space(2)

                PlainText {
                  width: parent.width
                  text: Model.neutralizeMarkup(modelData.name)
                  bold: !otherDevice
                  foreground: otherDevice ? Commons.Color.muted : root.foreground
                }
                PlainText {
                  width: parent.width
                  dim: !otherDevice
                  pixelSize: Style.font.caption
                  foreground: otherDevice ? Commons.Color.muted : root.foreground
                  wrapMode: Text.NoWrap
                  elide: Text.ElideRight
                  text: {
                    var bits = []
                    if (device && modelData.udid === device.udid) bits.push(t("backup.forDevice"))
                    else bits.push(t("backup.otherDevice"))
                    if (modelData.ios) bits.push(t("device.ios").arg(modelData.ios))
                    bits.push(modelData.encrypted ? t("backup.encrypted") : t("backup.plain"))
                    if (modelData.bytes) bits.push(Model.formatBytes(modelData.bytes))
                    if (modelData.lastBackup) bits.push(Model.formatWhen(modelData.lastBackup))
                    return bits.join(" · ")
                  }
                }
              }

              MouseArea {
                anchors.fill: parent
                onClicked: if (backup) backup.selectedBackupUdid = modelData.udid
              }
            }
          }
        }

        Toggle {
          width: parent.width
          visible: !root.jobRunning
          label: t("action.encrypt")
          checked: root.encryptBackup
          foreground: root.foreground
          onClicked: root.setEncryptBackup(!root.encryptBackup)
        }

        Column {
          width: parent.width
          spacing: Style.space(6)
          visible: root.passwordVisible

          PlainText {
            text: t("password.label")
            dim: true
            pixelSize: Style.font.caption
            foreground: root.foreground
          }
          TextField {
            id: passwordField
            width: parent.width
            password: true
            placeholderText: root.encryptBackup ? t("password.placeholder") : t("password.offHint")
            text: root.passwordDraft
            onTextChanged: root.passwordDraft = text
            enabled: !root.jobRunning
          }
        }

        Toggle {
          width: parent.width
          visible: backup && backup.paired && !backup.jobRunning
          label: t("action.fullBackup")
          checked: root.fullBackup
          foreground: root.foreground
          onClicked: root.fullBackup = !root.fullBackup
        }

        PlainText {
          visible: backup && backup.lastError !== "" && !backup.jobRunning
          width: parent.width
          text: backup ? Model.neutralizeMarkup(backup.lastError) : ""
          foreground: Commons.Color.urgent
        }

        PlainText {
          visible: backup && !backup.jobRunning && backup.jobKind === "backup" && backup.jobPercent === 100 && backup.lastError === ""
          width: parent.width
          text: t("status.backupDone")
          foreground: root.foreground
        }
        PlainText {
          visible: backup && !backup.jobRunning && backup.jobKind === "restore" && backup.jobPercent === 100 && backup.lastError === ""
          width: parent.width
          text: t("status.restoreDone")
          foreground: root.foreground
        }

        Flow {
          width: parent.width
          spacing: Style.space(8)

          Button {
            visible: backup && backup.connected && !backup.paired && !backup.jobRunning
            text: t("action.pair")
            foreground: root.foreground
            onClicked: backup.pair()
          }
          Button {
            visible: backup && backup.paired && !backup.jobRunning
            text: t("action.backup")
            foreground: root.foreground
            onClicked: root.startBackup()
          }
          Button {
            visible: backup && backup.paired && !backup.jobRunning && backup.selectedBackupUdid !== ""
            text: t("action.restore")
            foreground: root.foreground
            onClicked: root.startRestore()
          }
          Button {
            visible: backup && backup.jobRunning
            text: t("action.cancel")
            foreground: root.foreground
            onClicked: backup.cancelJob()
          }
          Button {
            visible: backup && !backup.jobRunning
            text: t("action.refresh")
            foreground: root.foreground
            onClicked: backup.refresh()
          }
          Button {
            visible: backup && !backup.jobRunning
            text: t("action.openFolder")
            foreground: root.foreground
            onClicked: backup.openFolder()
          }
        }

        PlainText {
          visible: backup && backup.paired
          width: parent.width
          dim: true
          pixelSize: Style.font.caption
          foreground: root.foreground
          text: t("hint.restoreIos")
        }
      }
      }

      ConfirmDialog {
        id: confirm
        anchors.fill: parent
        opened: root.restoreArmed
        message: {
          var chosen = backup ? Model.backupForUdid(backup.backups, backup.selectedBackupUdid) : null
          var name = chosen ? Model.neutralizeMarkup(chosen.name) : t("hero.none")
          return t("restore.confirm").arg(name)
        }
        confirmText: t("restore.confirmAction")
        onCanceled: root.restoreArmed = false
        onConfirmed: root.confirmRestore()
      }
    }
  }
}
