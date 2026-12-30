# Octimus image builder

This repository builds the Octimus-I and Octimus-Steam system images by Octalanes. It is not for general Armbian builds.

## Build

```bash
git clone git@github.com:Octa-Lanes/armbian-build.git
cd armbian-build
./compile.sh octimus-i
./compile.sh octimus-steam
```

Run the command of the board that you need. It asks no questions, and nothing has to be run on the board afterwards.

## Output

Everything is in `output/images/`. `<image>` is `Armbian-unofficial_25.11.0-trunk_Radxa-cm4-io_noble_vendor_6.1.115_gnome`.

| Board         | File or folder                               | Flash with                                             |
| ------------- | -------------------------------------------- | ------------------------------------------------------ |
| Octimus-I     | `<image>_octimus-i_desktop.img`              | [balenaEtcher](https://etcher.balena.io/) or `dd`      |
| Octimus-Steam | `octimus-steam-armbian-flash-<YYYYMMDD>/`    | RKDevTool on Windows, see the `README.md` in the folder |

The Octimus-Steam build also makes `<image>_octimus-steam_desktop.img`, for an SD card.

## Before the first build

- **System:** Linux or WSL2 with Docker, or Ubuntu 24.04 with `sudo`.
- **Disk space:** 60 GB free.
- **Memory:** 8 GB, with 6.5 GB free when the build starts.
- **Passwords:** write `userpatches/octimus-i.passwords` with the two lines below. Without this file, the build writes
  random passwords to it. Every machine gets the same passwords, and git ignores the file, so keep a copy.
  ```text
  root:<password>
  sun108:<password>
  ```
- **RKDevTool, for Octimus-Steam:** copy `RKDevTool.exe`, `Language` and `bin` to
  `userpatches/extensions/octimus-steam/rkdevtool/`. Without them, the flash folder has no RKDevTool.

## Good to know

- **Serial number:** every image has a test value. Set `serialNumber` in `/user-data/machine-info.json` on each machine
  and reboot.
- **Time zone:** `Asia/Bangkok`. Change `OCTIMUS_TIMEZONE` in `userpatches/config-octimus-i.conf`, for both boards.
- **Browser:** Chromium stays at 135 and gets no security updates, also with `apt upgrade`.
- **Storage:** the SD card or eMMC must be 32 GB or larger.
