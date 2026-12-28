.pragma library

var UDID_RE = /^(?:[A-Fa-f0-9]{40}|[A-Fa-f0-9]{24}|[A-Fa-f0-9]{8}-[A-Fa-f0-9]{16})$/
var MAX_NAME = 80
var MAX_LINE = 240
var MAX_DEVICES = 8
var MAX_BACKUPS = 32
var ALLOWED_PACKAGES = ["libimobiledevice", "usbmuxd", "xdg-utils"]

function clip(value, maxLen) {
  var text = String(value == null ? "" : value)
  if (text.length > maxLen) return text.slice(0, maxLen)
  return text
}

function neutralizeMarkup(value) {
  return clip(value, MAX_LINE)
    .replace(/&/g, "＆")
    .replace(/</g, "‹")
    .replace(/>/g, "›")
}

function validUdid(value) {
  return UDID_RE.test(String(value || ""))
}

function validBackupDir(value) {
  var path = stripControls(value).trim()
  if (path === "" || path.length > 240) return false
  if (path.indexOf("\0") !== -1) return false
  if (path.indexOf("..") !== -1) return false
  if (path === "~" || path.indexOf("~/") === 0) return path !== "~"
  return path.charAt(0) === "/"
}

function stripControls(value) {
  return String(value == null ? "" : value).replace(/[\u0000-\u001f\u007f]/g, "")
}

function cleanName(value) {
  return clip(stripControls(value).trim(), MAX_NAME)
}

function parseJson(text) {
  try {
    return JSON.parse(String(text || ""))
  } catch (e) {
    return null
  }
}

function asArray(value, maxLen) {
  if (!value || !(value instanceof Array)) return []
  var out = []
  var n = Math.min(value.length, maxLen)
  for (var i = 0; i < n; i++) out.push(value[i])
  return out
}

function cleanPackages(value) {
  var raw = asArray(value, 8)
  var out = []
  for (var i = 0; i < raw.length; i++) {
    var name = String(raw[i] || "")
    if (ALLOWED_PACKAGES.indexOf(name) === -1) continue
    if (out.indexOf(name) !== -1) continue
    out.push(name)
  }
  return out
}

function installCommand(packages) {
  var pkgs = cleanPackages(packages)
  if (pkgs.length === 0) return ""
  return "omarchy pkg add " + pkgs.join(" ")
}

function parseStatus(text) {
  var raw = parseJson(text)
  if (!raw || typeof raw !== "object") {
    return {
      ok: false,
      toolsOk: false,
      missingPackages: [],
      installCommand: "",
      devices: [],
      backups: [],
      backupDir: "",
      error: "Could not read device status"
    }
  }

  var devices = []
  var rawDevices = asArray(raw.devices, MAX_DEVICES)
  for (var i = 0; i < rawDevices.length; i++) {
    var d = rawDevices[i] || {}
    var udid = String(d.udid || "")
    if (!validUdid(udid)) continue
    devices.push({
      udid: udid,
      name: cleanName(d.name) || "iPhone",
      product: clip(stripControls(d.product), 40),
      ios: clip(stripControls(d.ios), 20),
      paired: d.paired === true,
      locked: d.locked === true
    })
  }

  var backups = []
  var rawBackups = asArray(raw.backups, MAX_BACKUPS)
  for (var j = 0; j < rawBackups.length; j++) {
    var b = rawBackups[j] || {}
    var budid = String(b.udid || "")
    if (!validUdid(budid)) continue
    backups.push({
      udid: budid,
      name: cleanName(b.name) || "iPhone",
      ios: clip(stripControls(b.ios), 20),
      lastBackup: clip(stripControls(b.lastBackup), 40),
      encrypted: b.encrypted === true,
      bytes: Math.max(0, Number(b.bytes) || 0),
      complete: b.complete === true
    })
  }

  var missingPackages = cleanPackages(raw.missingPackages)
  return {
    ok: raw.ok !== false,
    toolsOk: raw.toolsOk === true,
    missingPackages: missingPackages,
    installCommand: installCommand(missingPackages),
    devices: devices,
    backups: backups,
    backupDir: clip(stripControls(raw.backupDir), 240),
    error: clip(stripControls(raw.error), MAX_LINE)
  }
}

function parseJobEvent(line) {
  var raw = parseJson(line)
  if (!raw || typeof raw !== "object") return null
  var type = String(raw.type || "")
  if (type !== "progress" && type !== "done" && type !== "error" && type !== "log") return null
  return {
    type: type,
    percent: Math.max(0, Math.min(100, Number(raw.percent) || 0)),
    message: clip(stripControls(raw.message), MAX_LINE),
    ok: raw.ok === true
  }
}

function formatBytes(bytes) {
  var n = Math.max(0, Number(bytes) || 0)
  if (n < 1024) return String(Math.round(n)) + " B"
  var units = ["KB", "MB", "GB", "TB"]
  var value = n / 1024
  var unit = 0
  while (value >= 1024 && unit < units.length - 1) {
    value /= 1024
    unit++
  }
  var digits = value >= 10 || unit === 0 ? 0 : 1
  return value.toFixed(digits) + " " + units[unit]
}

function backupForUdid(backups, udid) {
  if (!backups) return null
  for (var i = 0; i < backups.length; i++) {
    if (String(backups[i].udid) === String(udid)) return backups[i]
  }
  return null
}

function formatWhen(iso) {
  var text = String(iso || "")
  if (text === "") return ""
  var date = new Date(text)
  if (isNaN(date.getTime())) return clip(text, 40)
  return date.toISOString().slice(0, 10)
}
