# iPhone Backup

Back up and restore an iPhone over USB from the Omarchy bar.

This repository is public source for other people to clone and install. It is provided as is, with no warranty and no liability. Read [DISCLAIMER.md](DISCLAIMER.md) before you grab it.

## What else is required

Adding this plugin does **not** install the USB tools. The plugin needs these packages on the machine:

| Package | Why it is required |
|---|---|
| `libimobiledevice` | Provides `idevice_id`, `idevicepair`, `ideviceinfo`, and `idevicebackup2` |
| `usbmuxd` | USB daemon that talks to the iPhone. A stock Omarchy install often already has `libimobiledevice` through `upower`, and still needs `usbmuxd` |

Install both before pairing or backing up:

```bash
omarchy pkg add libimobiledevice usbmuxd
```

Omarchy already includes `python` and `xdg-utils`, which the plugin uses to run its helper and to open the backup folder.

You also need:

- A USB cable
- The iPhone unlocked
- Trust tapped on the iPhone when it asks

`usbmuxd` does not need to be enabled by hand. It starts when an Apple USB device is plugged in. With no phone attached, the service sitting idle is normal.

## Install the plugin

Install the packages above first. Then put this repository where Omarchy loads plugins:

```bash
omarchy plugin add https://github.com/agiletenac1ty/agt.iphone-backup.git --enable
```

Or copy the repository to `~/.config/omarchy/plugins/io.github.agiletenac1ty.iphone-backup` and enable `io.github.agiletenac1ty.iphone-backup` on the bar.

If the packages are missing, the bar panel says which ones are missing and shows the install command. The panel can also open a terminal to install them.

## Remove the plugin

```bash
omarchy plugin remove io.github.agiletenac1ty.iphone-backup
```

That removes the plugin. It does not remove `libimobiledevice`, `usbmuxd`, or any backups already written under the backup folder.

## Use

1. Install `libimobiledevice` and `usbmuxd` if they are not already installed.
2. Plug in the iPhone, unlock it, and tap Trust.
3. Click the phone icon on the bar.
4. Choose the backup folder and whether the backup is encrypted.
5. Back up, or pick a saved backup and restore it.

An unencrypted backup follows this command sequence:

```bash
idevice_id -l
idevice_id -l
idevicepair validate
idevicebackup2 backup --full ~/Backups/iPhone
```

The second `idevice_id -l` is what prompts Trust on the iPhone. `idevicepair validate` confirms the pairing. `idevicebackup2 backup --full` writes an unencrypted backup. The panel does not run `idevicebackup2 encryption off` for that path. The panel uses the folder chosen in the UI in place of that example path. While the backup runs, the panel and the bar show the percent done.

The default backup folder is `~/Backups/iPhone`. Paste or type another absolute folder, including a path outside the home directory. The backup folder must be owned by your user. The plugin uses the chosen path as given and does not resolve it through symlinks. Before a backup, restore, or folder open, the plugin opens that folder without following symlinks, sets it to `0700`, and refuses it if it stays readable or writable by group or other users. Backup and restore then use the opened folder, so the destination cannot be swapped by renaming the path. On an NTFS volume this changes the Linux mode only. Windows keeps using the folder's existing NTFS ACL. A symlink cannot be used as the backup folder or as a parent of that folder. If the iPhone produces no backup or restore output for 5 minutes, or 10 minutes while it waits for the passcode, the job stops. The same limit applies if the backup tool closes its output and keeps running. Restore replaces data on the phone and restarts it.

## License

This plugin is released under the MIT License. See [LICENSE](LICENSE).

## Disclaimer

If you clone, download, fork, install, or otherwise grab this repository, you do so at your own risk. The plugin is provided as is, with no warranty, and with no liability for any loss or damage. Backup can fail. Restore replaces data on the phone. A lost encryption password can make a backup unusable.

The full disclaimer is in [DISCLAIMER.md](DISCLAIMER.md). If you do not agree to it, do not grab, install, or use the plugin.
