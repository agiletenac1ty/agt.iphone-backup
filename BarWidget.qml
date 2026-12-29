import QtQuick
import qs.Commons
import qs.Commons as Commons
import qs.Ui
import "Model.js" as Model

BarWidget {
  id: root
  moduleName: "io.github.agiletenac1ty.iphone-backup"

  readonly property string helperPath: {
    var url = Qt.resolvedUrl("bin/iphone-backup").toString()
    return url.replace(/^file:\/\//, "")
  }

  readonly property bool opened: panelLoader.item ? panelLoader.item.opened === true : false
  readonly property bool popoutSwitchClosing: panelLoader.item ? panelLoader.item.popoutSwitchClosing === true : false

  readonly property string barGlyph: {
    if (backup.jobRunning) return "󰁯"
    if (backup.connected && backup.paired) return "󰄜"
    if (backup.connected) return "󰥎"
    return "󰄢"
  }

  readonly property string barTooltip: {
    if (backup.statusReady && backup.missingPackages && backup.missingPackages.length > 0)
      return strings.t("tooltip.deps")
    if (backup.jobRunning)
      return Model.neutralizeMarkup(strings.t("tooltip.busyPercent").arg(backup.jobKind || "backup").arg(Math.round(backup.jobPercent)))
    if (backup.connected && !backup.paired) return strings.t("tooltip.unpaired")
    if (backup.connected) return Model.neutralizeMarkup(strings.t("tooltip.connected").arg(backup.device.name))
    return strings.t("tooltip.idle")
  }

  Commons.Translations { id: strings; directory: Qt.resolvedUrl("i18n") }

  Service {
    id: backup
    settings: root.settings
    helperPath: root.helperPath
    panelOpen: root.opened
  }

  function persistSettings(values) {
    var entry = { id: root.moduleName }
    for (var existing in root.settings) if (existing !== "id") entry[existing] = root.settings[existing]
    for (var key in values) entry[key] = values[key]
    root.settings = entry
    backup.settings = entry
    if (root.bar && root.bar.shell && typeof root.bar.shell.updateEntryInline === "function")
      root.bar.shell.updateEntryInline(root.moduleName, entry)
  }

  function injectPanel() {
    var target = panelLoader.item
    if (!target) return
    if ("bar" in target) target.bar = root.bar
    if ("settings" in target) target.settings = root.settings
    if ("anchorItem" in target) target.anchorItem = button
    if ("hostWidget" in target) target.hostWidget = root
    if ("backup" in target) target.backup = backup
    if ("strings" in target) target.strings = strings
  }

  function open() {
    if (panelLoader.item && panelLoader.item.open) panelLoader.item.open()
  }

  function close() {
    if (panelLoader.item && panelLoader.item.close) panelLoader.item.close()
  }

  function togglePanel() {
    if (panelLoader.item && panelLoader.item.toggle) panelLoader.item.toggle()
  }

  function closeForPopoutSwitch() {
    if (panelLoader.item) panelLoader.item.closeForPopoutSwitch()
  }

  implicitWidth: button.implicitWidth
  implicitHeight: button.implicitHeight

  onBarChanged: injectPanel()
  onSettingsChanged: {
    backup.settings = root.settings
    injectPanel()
  }

  Loader {
    id: panelLoader
    active: true
    source: Qt.resolvedUrl("Panel.qml")
    visible: false
    onLoaded: {
      root.injectPanel()
      Qt.callLater(root.injectPanel)
    }
  }

  ShellIpc {
    target: "io.github.agiletenac1ty.iphone-backup"
    function open(): void { root.open() }
    function close(): void { root.close() }
    function show(): void { root.open() }
    function hide(): void { root.close() }
    function toggle(): void { root.togglePanel() }
    function refresh(): void { backup.refresh() }
  }

  BarIconButton {
    id: button
    anchors.fill: parent
    bar: root.bar
    text: root.barGlyph
    slotSize: Style.bar.statusSlot
    tooltipText: root.barTooltip
    onPressed: function(mouseButton) {
      if (mouseButton === Qt.RightButton) backup.refresh()
      else root.togglePanel()
    }
  }
}
