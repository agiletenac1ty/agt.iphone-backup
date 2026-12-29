const fs = require("fs")
const path = require("path")
const vm = require("vm")

const source = fs.readFileSync(path.join(__dirname, "..", "Model.js"), "utf8")
  .replace(".pragma library", "")
const context = { console }
vm.createContext(context)
vm.runInContext(source, context)

function assert(cond, message) {
  if (!cond) {
    console.error("FAIL", message)
    process.exitCode = 1
  } else {
    console.log("ok", message)
  }
}

assert(context.validUdid("00008130-00110D983CF3803A"), "modern udid")
assert(!context.validUdid("<img src=x>"), "markup udid rejected")
assert(context.validBackupDir("/home/la/Backups/iPhone"), "absolute backup dir")
assert(context.validBackupDir("~/Backups/iPhone"), "tilde backup dir")
assert(context.validBackupDir("/tmp/iphone"), "absolute path shape accepted")
assert(context.validBackupDir("/mnt/myData/ml-my/ml/iTunes-MobileSync/Backup/"), "folder outside home accepted")
assert(context.normalizeBackupDir("  \"/mnt/myData/Backups/iPhone/\"  ") === "/mnt/myData/Backups/iPhone", "quoted pasted path normalized")
assert(context.normalizeBackupDir("file:///mnt/myData/Backups/iPhone") === "/mnt/myData/Backups/iPhone", "file url pasted path normalized")
assert(!context.validBackupDir("Backups/iPhone"), "relative path rejected")
assert(!context.validBackupDir("../Backups"), "parent path rejected")
assert(!context.validBackupDir("/"), "filesystem root rejected")
assert(!context.validBackupDir("<img src=x>"), "markup path rejected")
assert(context.neutralizeMarkup("<img src=x>").indexOf("<") === -1, "markup neutralized")
assert(context.neutralizeMarkup("a&b").indexOf("&") === -1, "ampersand neutralized")

const status = context.parseStatus(JSON.stringify({
  ok: true,
  toolsOk: true,
  backupDir: "/home/la/Backups/iPhone",
  devices: [
    { udid: "00008130-00110D983CF3803A", name: "<b>Phone</b>", ios: "18.2", paired: true, willEncrypt: false },
    { udid: "<script>", name: "bad", paired: true }
  ],
  backups: [
    { udid: "00008130-00110D983CF3803A", name: "Phone", encrypted: true, bytes: 2048, complete: true }
  ]
}))
assert(status.devices.length === 1, "invalid device dropped")
assert(status.devices[0].name.indexOf("<") !== -1, "name kept for PlainText path")
assert(status.devices[0].willEncrypt === false, "willEncrypt parsed")
assert(status.backups[0].encrypted === true, "encrypted flag")
assert(context.formatBytes(2048) === "2 KB", "bytes format")
assert(context.formatWhen("2026-12-27T18:30:00Z") === "2026-12-27", "backup date")

const ordered = context.sortBackupsForDevice([
  { udid: "00008027-000544D21140402E", name: "iPad" },
  { udid: "00008130-00110D983CF3803A", name: "Phone" },
  { udid: "00008150-000274260A00C01C", name: "Other" }
], "00008130-00110D983CF3803A")
assert(ordered[0].udid === "00008130-00110D983CF3803A", "connected device backup first")
assert(ordered[1].udid === "00008027-000544D21140402E", "other backups keep their order")
assert(ordered.length === 3, "sort keeps every backup")

const missing = context.parseStatus(JSON.stringify({
  ok: true,
  toolsOk: false,
  missingPackages: ["usbmuxd", "<img src=x>", "libimobiledevice", "usbmuxd", "evil"],
  installCommand: "rm -rf /",
  devices: [],
  backups: []
}))
assert(missing.missingPackages.join(",") === "usbmuxd,libimobiledevice", "unknown packages dropped")
assert(missing.installCommand === "omarchy pkg add usbmuxd libimobiledevice", "install command rebuilt from allowlist")
assert(missing.installCommand.indexOf("rm") === -1, "helper install command ignored")

const event = context.parseJobEvent('{"type":"progress","percent":150,"message":"<x>"}')
assert(event.percent === 100, "percent clamped")
assert(event.message.indexOf("<") !== -1, "job message left for PlainText")
assert(context.parseJobEvent("not json") === null, "bad job line")

if (!process.exitCode) console.log("all passed")
