#!/usr/bin/env python3
import json
import os
import plistlib
import subprocess
import sys
import tempfile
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

    def test_backup_dir_must_stay_in_home(self):
        with self.assertRaises(ValueError):
            mod.resolve_backup_dir("/tmp/iphone-backups")
        with self.assertRaises(ValueError):
            mod.resolve_backup_dir(str(mod.home_dir()))
        resolved = mod.resolve_backup_dir(str(mod.home_dir() / "Backups" / "iPhone"))
        self.assertTrue(str(resolved).startswith(str(mod.home_dir())))
        tilde = mod.resolve_backup_dir("~/Backups/iPhone")
        self.assertEqual(tilde, resolved)

    def test_percent_parse(self):
        self.assertEqual(mod.parse_percent("[====      ]  42% Finished"), 42.0)
        self.assertIsNone(mod.parse_percent("Receiving files"))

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

    def test_encrypted_backup_requires_password_in_environment(self):
        env = {k: v for k, v in os.environ.items() if k != "BACKUP_PASSWORD"}
        proc = subprocess.run(
            [
                sys.executable,
                str(HELPER),
                "backup",
                "--udid",
                "00008130-00110D983CF3803A",
                "--encrypt",
                "on",
            ],
            check=False,
            capture_output=True,
            text=True,
            env=env,
        )
        self.assertNotEqual(proc.returncode, 0)
        event = json.loads(proc.stdout.strip().splitlines()[-1])
        self.assertEqual(event["type"], "error")
        self.assertIn("password", event["message"].lower())


if __name__ == "__main__":
    unittest.main()
