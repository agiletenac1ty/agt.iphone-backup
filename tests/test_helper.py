#!/usr/bin/env python3
import json
import os
import plistlib
import stat
import subprocess
import sys
import tempfile
import threading
import time
import unittest
from datetime import datetime, timezone
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
HELPER = ROOT / "bin" / "iphone-backup"
sys.path.insert(0, str(ROOT / "bin"))

import importlib.machinery
import importlib.util

loader = importlib.machinery.SourceFileLoader("iphone_backup", str(HELPER))
spec = importlib.util.spec_from_loader(loader.name, loader)
mod = importlib.util.module_from_spec(spec)
loader.exec_module(mod)


class HelperTests(unittest.TestCase):
    def test_udid_accepts_known_shapes(self):
        self.assertTrue(mod.valid_udid("00008130-00110D983CF3803A"))
        self.assertTrue(mod.valid_udid("a" * 40))
        self.assertTrue(mod.valid_udid("b" * 24))

    def test_udid_rejects_markup_and_paths(self):
        self.assertFalse(mod.valid_udid("<img src=x>"))
        self.assertFalse(mod.valid_udid("../etc/passwd"))
        self.assertFalse(mod.valid_udid("00008130-00110D983CF3803A;reboot"))
        self.assertFalse(mod.valid_udid(""))

    def test_backup_dir_accepts_a_chosen_absolute_folder(self):
        with self.assertRaises(ValueError):
            mod.resolve_backup_dir(str(mod.home_dir()))
        with self.assertRaises(ValueError):
            mod.resolve_backup_dir("/")
        with self.assertRaises(ValueError):
            mod.resolve_backup_dir("Backups/iPhone")
        resolved = mod.resolve_backup_dir(str(mod.home_dir() / "Backups" / "iPhone"))
        self.assertTrue(str(resolved).startswith(str(mod.home_dir())))
        tilde = mod.resolve_backup_dir("~/Backups/iPhone")
        self.assertEqual(tilde, resolved)
        with tempfile.TemporaryDirectory() as tmp:
            outside = mod.resolve_backup_dir(tmp + "/")
            self.assertEqual(outside, Path(tmp))
            quoted = mod.resolve_backup_dir('"' + tmp + '"')
            self.assertEqual(quoted, Path(tmp))
        with tempfile.TemporaryDirectory() as tmp:
            target = Path(tmp) / "real"
            target.mkdir()
            link = Path(tmp) / "linked"
            link.symlink_to(target)
            with self.assertRaises(ValueError):
                mod.resolve_backup_dir(str(link))
        with self.assertRaises(ValueError):
            mod.resolve_backup_dir(str(mod.home_dir() / "Backups" / ".." / "iPhone"))

    def test_prepare_backup_dir_privacy(self):
        with tempfile.TemporaryDirectory(dir=mod.home_dir()) as tmp:
            created = Path(tmp) / "new-backups"
            mod.prepare_backup_dir(created)
            self.assertEqual(stat.S_IMODE(created.stat().st_mode), 0o700)
            existing = Path(tmp) / "existing"
            existing.mkdir()
            os.chmod(existing, 0o755)
            mod.prepare_backup_dir(existing)
            self.assertEqual(stat.S_IMODE(existing.stat().st_mode), 0o700)
        with tempfile.TemporaryDirectory() as tmp:
            outside = Path(tmp) / "chosen"
            outside.mkdir()
            os.chmod(outside, 0o755)
            mod.prepare_backup_dir(outside)
            self.assertEqual(stat.S_IMODE(outside.stat().st_mode), 0o700)
            original_uid = os.getuid
            try:
                os.getuid = lambda: outside.stat().st_uid + 1
                with self.assertRaises(ValueError):
                    mod.privatize_backup_dir(outside)
            finally:
                os.getuid = original_uid
            original_fchmod = os.fchmod

            def refuse_private(fd, mode):
                original_fchmod(fd, 0o755)

            try:
                os.fchmod = refuse_private
                with self.assertRaises(ValueError):
                    mod.privatize_backup_dir(outside)
            finally:
                os.fchmod = original_fchmod

    def test_pinned_backup_dir_survives_a_path_swap(self):
        with tempfile.TemporaryDirectory() as tmp:
            chosen = Path(tmp) / "chosen"
            chosen.mkdir()
            fd = mod.open_backup_dir(chosen, create=False)
            try:
                moved = Path(tmp) / "moved"
                chosen.rename(moved)
                chosen.mkdir()
                pinned = Path(mod.pinned_backup_path(fd))
                (pinned / "marker").write_text("pinned", encoding="utf-8")
                self.assertTrue((moved / "marker").is_file())
                self.assertFalse((chosen / "marker").exists())
                self.assertEqual(stat.S_IMODE(os.fstat(fd).st_mode), 0o700)
            finally:
                os.close(fd)

    def test_backup_dir_rejects_a_symlink_parent(self):
        with tempfile.TemporaryDirectory() as tmp:
            real_parent = Path(tmp) / "real"
            real_parent.mkdir()
            target = real_parent / "Backup"
            target.mkdir()
            os.chmod(target, 0o755)
            link_parent = Path(tmp) / "link"
            link_parent.symlink_to(real_parent)
            chosen = link_parent / "Backup"
            with self.assertRaises(ValueError):
                mod.resolve_backup_dir(str(chosen))
            with self.assertRaises(ValueError):
                mod.open_backup_dir(chosen, create=False)
            with self.assertRaises(ValueError):
                mod.prepare_backup_dir(chosen)
            self.assertEqual(stat.S_IMODE(target.stat().st_mode), 0o755)

    def test_silent_backup_tool_stops_after_stall(self):
        with tempfile.TemporaryDirectory() as tmp:
            fake = Path(tmp) / "idevicebackup2"
            fake.write_text("#!/bin/sh\nsleep 30\n", encoding="utf-8")
            fake.chmod(0o755)
            original_path = os.environ.get("PATH", "")
            original_stall = mod.STALL_TIMEOUT
            original_grace = mod.STOP_GRACE
            try:
                os.environ["PATH"] = tmp + os.pathsep + original_path
                mod.STALL_TIMEOUT = 1
                mod.STOP_GRACE = 1
                started = time.monotonic()
                code = mod.run_backup_tool(["backup", tmp], os.environ.copy())
                elapsed = time.monotonic() - started
            finally:
                os.environ["PATH"] = original_path
                mod.STALL_TIMEOUT = original_stall
                mod.STOP_GRACE = original_grace
            self.assertNotEqual(code, 0)
            self.assertLess(elapsed, 10)

    def test_backup_tool_closed_output_and_still_running_is_stopped(self):
        with tempfile.TemporaryDirectory() as tmp:
            fake = Path(tmp) / "idevicebackup2"
            fake.write_text(
                "#!/bin/sh\n"
                "echo started\n"
                "exec 1>&- 2>&-\n"
                "sleep 30\n",
                encoding="utf-8",
            )
            fake.chmod(0o755)
            original_path = os.environ.get("PATH", "")
            original_stall = mod.STALL_TIMEOUT
            original_grace = mod.STOP_GRACE
            result = {}

            def run():
                result["code"] = mod.run_backup_tool(["backup", tmp], os.environ.copy())

            try:
                os.environ["PATH"] = tmp + os.pathsep + original_path
                mod.STALL_TIMEOUT = 1
                mod.STOP_GRACE = 1
                started = time.monotonic()
                worker = threading.Thread(target=run)
                worker.start()
                worker.join(10)
                elapsed = time.monotonic() - started
                if worker.is_alive():
                    mod.stop_child_hard()
                    worker.join(5)
                    self.fail("backup tool kept running after it closed output")
            finally:
                os.environ["PATH"] = original_path
                mod.STALL_TIMEOUT = original_stall
                mod.STOP_GRACE = original_grace
            self.assertNotEqual(result.get("code"), 0)
            self.assertLess(elapsed, 10)

    def test_verbose_backup_tool_finishes_with_a_bounded_queue(self):
        with tempfile.TemporaryDirectory() as tmp:
            fake = Path(tmp) / "idevicebackup2"
            fake.write_text(
                "#!/bin/sh\n"
                "i=0\n"
                "while [ \"$i\" -lt 400 ]; do\n"
                "  printf 'Backup [====] %s%%\\n' \"$((i % 100))\"\n"
                "  i=$((i + 1))\n"
                "done\n",
                encoding="utf-8",
            )
            fake.chmod(0o755)
            original_path = os.environ.get("PATH", "")
            original_queue = mod.OUTPUT_QUEUE_SIZE
            try:
                os.environ["PATH"] = tmp + os.pathsep + original_path
                mod.OUTPUT_QUEUE_SIZE = 4
                self.assertEqual(mod.OUTPUT_QUEUE_SIZE, 4)
                code = mod.run_backup_tool(["backup", tmp], os.environ.copy())
            finally:
                os.environ["PATH"] = original_path
                mod.OUTPUT_QUEUE_SIZE = original_queue
            self.assertEqual(code, 0)
            self.assertEqual(mod.queue.Queue(maxsize=mod.OUTPUT_QUEUE_SIZE).maxsize, 256)

    def test_percent_parse(self):
        self.assertEqual(mod.parse_percent("[====      ]  42% Finished"), 42.0)
        self.assertEqual(mod.parse_percent("[====      ]  42% (12.3 MB/1.2 GB)"), 42.0)
        self.assertEqual(mod.parse_percent("Backup     [####......]  42%"), 42.0)
        self.assertIsNone(mod.parse_percent("Receiving files"))
        self.assertIsNone(mod.parse_percent("           [====>     ]  12.3%"))
        self.assertIsNone(mod.parse_percent("Exiting..."))
        self.assertIsNone(mod.parse_percent("*** Waiting for passcode to be entered on the device ***"))

    def test_unencrypted_backup_lists_validates_and_skips_encryption(self):
        original = mod.backup_will_encrypt
        original_locked = mod.device_locked
        original_list = mod.list_udids
        original_pair = mod.pair_state
        called = {"encryption": False, "steps": []}

        def fake_set(udid, enabled, env):
            called["encryption"] = True
            return False, "should not change encryption"

        original_set = mod.set_encryption
        original_run = mod.run_backup_tool
        try:
            mod.backup_will_encrypt = lambda udid: False
            mod.device_locked = lambda udid: False
            mod.list_udids = lambda: called["steps"].append("list") or ["00008130-00110D983CF3803A"]
            mod.pair_state = lambda udid: called["steps"].append("validate") or True
            mod.set_encryption = fake_set
            seen = {}

            def fake_backup(argv, env, pass_fds=()):
                seen["argv"] = list(argv)
                seen["pass_fds"] = tuple(pass_fds)
                return 0

            mod.run_backup_tool = fake_backup
            with tempfile.TemporaryDirectory(dir=mod.home_dir()) as tmp:
                code = mod.cmd_backup("00008130-00110D983CF3803A", Path(tmp), False, "off")
            self.assertEqual(code, 0)
            self.assertFalse(called["encryption"])
            self.assertEqual(called["steps"], ["list", "list", "validate"])
            self.assertEqual(seen["argv"][:3], ["-u", "00008130-00110D983CF3803A", "backup"])
            self.assertIn("--full", seen["argv"])
            self.assertTrue(seen["argv"][-1].startswith("/proc/self/fd/"))
            self.assertEqual(len(seen["pass_fds"]), 1)
        finally:
            mod.backup_will_encrypt = original
            mod.device_locked = original_locked
            mod.list_udids = original_list
            mod.pair_state = original_pair
            mod.set_encryption = original_set
            mod.run_backup_tool = original_run

    def test_status_lists_fake_backup_and_strips_markup_in_plist_name(self):
        with tempfile.TemporaryDirectory(dir=mod.home_dir()) as tmp:
            udid = "00008130-00110D983CF3803A"
            folder = Path(tmp) / udid
            folder.mkdir()
            info = {
                "Device Name": "<img src=https://example.invalid/x>",
                "Product Version": "18.2",
                "Last Backup Date": datetime(2026, 12, 20, 15, 4, tzinfo=timezone.utc),
            }
            manifest = {"IsEncrypted": True}
            with (folder / "Info.plist").open("wb") as handle:
                plistlib.dump(info, handle)
            with (folder / "Manifest.plist").open("wb") as handle:
                plistlib.dump(manifest, handle)
            proc = subprocess.run(
                [sys.executable, str(HELPER), "--dir", tmp, "status"],
                check=False,
                capture_output=True,
                text=True,
                env={**os.environ, "LC_ALL": "C"},
            )
            self.assertEqual(proc.returncode, 0, proc.stderr)
            payload = json.loads(proc.stdout)
            self.assertTrue(payload["ok"])
            self.assertEqual(len(payload["backups"]), 1)
            backup = payload["backups"][0]
            self.assertEqual(backup["udid"], udid)
            self.assertTrue(backup["encrypted"])
            self.assertIn("<img", backup["name"])

    def test_restore_requires_yes_and_valid_udid(self):
        proc = subprocess.run(
            [sys.executable, str(HELPER), "restore", "--udid", "nope", "--source", "nope"],
            check=False,
            capture_output=True,
            text=True,
        )
        self.assertNotEqual(proc.returncode, 0)
        event = json.loads(proc.stdout.strip().splitlines()[-1])
        self.assertEqual(event["type"], "error")

    def test_missing_packages_name_usbmuxd_and_libimobiledevice(self):
        original = mod.which
        original_usbmuxd = mod.usbmuxd_present
        try:
            mod.which = lambda name: None
            mod.usbmuxd_present = lambda: False
            self.assertEqual(mod.missing_packages(), ["libimobiledevice", "usbmuxd", "xdg-utils"])
            self.assertFalse(mod.tools_ok())
            self.assertEqual(
                mod.install_command(),
                "omarchy pkg add libimobiledevice usbmuxd xdg-utils",
            )
            message = mod.missing_message()
            self.assertIn("usbmuxd", message)
            self.assertIn("libimobiledevice", message)
            self.assertIn("omarchy pkg add", message)
        finally:
            mod.which = original
            mod.usbmuxd_present = original_usbmuxd

    def test_status_reports_missing_packages_when_path_is_empty(self):
        proc = subprocess.run(
            [sys.executable, str(HELPER), "status"],
            check=False,
            capture_output=True,
            text=True,
            env={**os.environ, "PATH": "/nonexistent", "LC_ALL": "C"},
        )
        self.assertEqual(proc.returncode, 0, proc.stderr)
        payload = json.loads(proc.stdout)
        self.assertFalse(payload["toolsOk"])
        self.assertIn("libimobiledevice", payload["missingPackages"])
        if not Path("/usr/bin/usbmuxd").is_file():
            self.assertIn("usbmuxd", payload["missingPackages"])
        self.assertTrue(payload["installCommand"].startswith("omarchy pkg add "))
        self.assertIn("libimobiledevice", payload["error"])
        self.assertIn("omarchy pkg add", payload["error"])

    def test_password_is_not_an_argv_option(self):
        help_text = subprocess.run(
            [sys.executable, str(HELPER), "-h"],
            check=False,
            capture_output=True,
            text=True,
        ).stdout
        self.assertNotIn("--password", help_text)

    def test_pair_lists_twice_then_validates(self):
        calls = []
        original_list = mod.list_udids
        original_pair = mod.pair_state
        original_tools = mod.tools_ok
        try:
            mod.tools_ok = lambda: True
            mod.list_udids = lambda: calls.append("list") or ["00008130-00110D983CF3803A"]
            mod.pair_state = lambda udid: calls.append("validate") or True
            code = mod.cmd_pair("00008130-00110D983CF3803A")
            self.assertEqual(code, 0)
            self.assertEqual(calls, ["list", "list", "validate"])
        finally:
            mod.list_udids = original_list
            mod.pair_state = original_pair
            mod.tools_ok = original_tools

    def test_encrypted_backup_requires_password_in_environment(self):
        original_locked = mod.device_locked
        original_encrypt = mod.backup_will_encrypt
        original_list = mod.list_udids
        original_pair = mod.pair_state
        original_env = os.environ.pop("BACKUP_PASSWORD", None)
        try:
            mod.device_locked = lambda udid: False
            mod.backup_will_encrypt = lambda udid: False
            mod.list_udids = lambda: ["00008130-00110D983CF3803A"]
            mod.pair_state = lambda udid: True
            with tempfile.TemporaryDirectory(dir=mod.home_dir()) as tmp:
                code = mod.cmd_backup("00008130-00110D983CF3803A", Path(tmp), False, "on")
            self.assertNotEqual(code, 0)
        finally:
            mod.device_locked = original_locked
            mod.backup_will_encrypt = original_encrypt
            mod.list_udids = original_list
            mod.pair_state = original_pair
            if original_env is not None:
                os.environ["BACKUP_PASSWORD"] = original_env

    def test_open_folder_creates_a_private_directory(self):
        original_which = mod.which
        original_popen = mod.subprocess.Popen
        try:
            mod.which = lambda name: "/usr/bin/xdg-open" if name == "xdg-open" else original_which(name)
            mod.subprocess.Popen = lambda *args, **kwargs: None
            with tempfile.TemporaryDirectory(dir=mod.home_dir()) as tmp:
                folder = Path(tmp) / "opened"
                code = mod.cmd_open_folder(folder)
                self.assertEqual(code, 0)
                self.assertEqual(stat.S_IMODE(folder.stat().st_mode), 0o700)
        finally:
            mod.which = original_which
            mod.subprocess.Popen = original_popen


if __name__ == "__main__":
    unittest.main()
