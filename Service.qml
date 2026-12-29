import QtQuick
import Quickshell
import Quickshell.Io
import qs.Commons
import "Model.js" as Model

Item {
  id: root

  property var settings: ({})
  property bool panelOpen: false
  property string helperPath: ""

  property bool toolsOk: false
  property bool statusReady: false
  property bool installing: false
  property var missingPackages: []
  property string installCommand: ""
  property var devices: []
  property var backups: []
  property string backupDir: ""
  property string lastError: ""
  property string jobKind: ""
  property string jobMessage: ""
  property real jobPercent: 0
  property bool jobRunning: false
  property string selectedUdid: ""
  property string selectedBackupUdid: ""

  readonly property var device: {
    if (devices.length === 0) return null
    if (selectedUdid !== "") {
      for (var i = 0; i < devices.length; i++) {
        if (String(devices[i].udid) === selectedUdid) return devices[i]
      }
    }
    return devices[0]
  }
  readonly property bool connected: device !== null
  readonly property bool paired: connected && device.paired === true
  readonly property var currentBackup: device ? Model.backupForUdid(backups, device.udid) : null
  readonly property int pollMs: Math.max(3000, Math.min(60000, intSetting("pollIntervalSec", 5) * 1000))

  function setting(name, fallback) {
    var value = settings ? settings[name] : undefined
    return value === undefined || value === null ? fallback : value
  }

  function intSetting(name, fallback) {
    var n = parseInt(String(setting(name, fallback)), 10)
    return isNaN(n) ? fallback : n
  }

  function configuredDir() {
    return String(setting("backupDir", "") || "")
  }

  function helperArgs(extra) {
    var args = ["python3", helperPath]
    var dir = configuredDir()
    if (dir !== "") {
      args.push("--dir")
      args.push(dir)
    }
    for (var i = 0; i < extra.length; i++) args.push(extra[i])
    return args
  }

  function refresh() {
    if (helperPath === "" || statusProcess.running || jobRunning) return
    statusProcess.command = helperArgs(["status"])
    statusProcess.running = true
    statusWatch.restart()
  }

  function applyStatus(text) {
    var parsed = Model.parseStatus(text)
    toolsOk = parsed.toolsOk
    missingPackages = parsed.missingPackages
    installCommand = parsed.installCommand
    if (toolsOk && missingPackages.length === 0) installing = false
    devices = parsed.devices
    backups = parsed.backups
    backupDir = parsed.backupDir
    statusReady = true
    if (!parsed.ok && parsed.error) lastError = parsed.error
    if (device) selectedUdid = device.udid
    else selectedUdid = ""
    if (selectedBackupUdid === "" && currentBackup) selectedBackupUdid = currentBackup.udid
    if (selectedBackupUdid !== "" && !Model.backupForUdid(backups, selectedBackupUdid) && backups.length > 0)
      selectedBackupUdid = backups[0].udid
  }

  function startJob(kind, extra, password) {
    if (jobRunning || helperPath === "") return
    lastError = ""
    jobKind = kind
    jobMessage = kind === "backup" ? "Starting backup" : ""
    jobPercent = 0
    jobRunning = true
    var env = { LC_ALL: "C" }
    if (password) env.BACKUP_PASSWORD = String(password)
    jobProcess.environment = env
    jobProcess.command = helperArgs(extra)
    jobProcess.running = true
  }

  function pair() {
    if (!device) return
    startJob("pair", ["pair", "--udid", device.udid], "")
  }

  function backup(full, password, encrypt) {
    if (!device || !device.paired) return
    var extra = ["backup", "--udid", device.udid]
    if (full) extra.push("--full")
    extra.push("--encrypt")
    extra.push(encrypt ? "on" : "off")
    startJob("backup", extra, password)
  }

  function restore(password) {
    if (!device || !device.paired) return
    var source = selectedBackupUdid
    if (!Model.validUdid(source)) {
      lastError = "Pick a backup to restore"
      return
    }
    startJob("restore", ["restore", "--udid", device.udid, "--source", source, "--yes"], password)
  }

  function cancelJob() {
    if (!jobProcess.running) return
    jobProcess.signal(2)
    cancelTimer.restart()
  }

  function openFolder() {
    if (helperPath === "") return
    folderProcess.command = helperArgs(["open-folder"])
    folderProcess.running = true
  }

  function installMissing() {
    var command = Model.installCommand(missingPackages)
    if (command === "" || installing) return
    installing = true
    lastError = ""
    Quickshell.execDetached(["omarchy-launch-floating-terminal-with-presentation", command])
    installWatch.restart()
  }

  function handleJobLine(line) {
    var event = Model.parseJobEvent(line)
    if (!event) return
    if (event.message) jobMessage = event.message
    if (event.type === "progress") jobPercent = event.percent
    if (event.type === "done") {
      jobPercent = 100
      lastError = ""
    }
    if (event.type === "error") lastError = event.message || "Failed"
  }

  Timer {
    interval: root.pollMs
    running: root.helperPath !== ""
    repeat: true
    triggeredOnStart: true
    onTriggered: root.refresh()
  }

  Timer {
    id: cancelTimer
    interval: 2500
    onTriggered: {
      if (jobProcess.running) jobProcess.signal(15)
    }
  }

  Timer {
    id: installWatch
    interval: 2000
    repeat: true
    property int ticks: 0
    onTriggered: {
      ticks += 1
      root.refresh()
      if ((root.toolsOk && root.missingPackages.length === 0) || ticks > 90) {
        root.installing = false
        ticks = 0
        stop()
      }
    }
    onRunningChanged: if (running) ticks = 0
  }

  Timer {
    id: statusWatch
    interval: 12000
    onTriggered: {
      if (statusProcess.running) statusProcess.signal(15)
    }
  }

  Process {
    id: statusProcess
    running: false
    command: []
    environment: ({ LC_ALL: "C" })
    stdout: StdioCollector { id: statusOut; waitForEnd: true }
    stderr: StdioCollector { id: statusErr; waitForEnd: true }
    onExited: function(exitCode) {
      statusWatch.stop()
      var text = String(statusOut.text || "")
      if (text.length > 65536) text = text.slice(0, 65536)
      if (exitCode === 0 || text !== "") root.applyStatus(text)
      else {
        root.statusReady = true
        root.lastError = Model.clip(String(statusErr.text || "Could not list devices"), 240)
      }
    }
  }

  Process {
    id: jobProcess
    running: false
    command: []
    stdout: SplitParser { onRead: function(data) { root.handleJobLine(data) } }
    stderr: SplitParser { onRead: function(data) { root.handleJobLine(data) } }
    onExited: function(exitCode) {
      root.jobRunning = false
      cancelTimer.stop()
      jobProcess.environment = ({ LC_ALL: "C" })
      if (exitCode === 0) {
        root.lastError = ""
        if (root.jobPercent < 100) root.jobPercent = 100
      } else if (root.lastError === "") {
        root.lastError = root.jobMessage || "Failed"
      }
      root.refresh()
    }
  }

  Process {
    id: folderProcess
    running: false
    command: []
    stdout: StdioCollector { waitForEnd: true }
  }
}
