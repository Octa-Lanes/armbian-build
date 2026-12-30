# Octimus-Steam (RK3576) - flash with RKDevTool

Armbian Noble (Ubuntu 24.04) with the GNOME desktop and the vendor kernel @KERNEL@. Built on @DATE@ with
`./compile.sh octimus-steam`.

**Tick "Write by Address" before you press Run.** Without it the flash fails.

## Steps

**Flashing erases everything on the eMMC of the board.**

1. Run `RKDevTool.exe` from this folder. It loads `config.cfg` by itself (8 rows).
2. Connect the USB OTG port of the board to the PC and put the board in Loader or MASKROM mode. RKDevTool must show a
   found device.
3. Tick **Write by Address** (below the list).
4. Press **Run**.
5. If RKDevTool asks "Do you want to update image download address?", answer **No**.
6. Do not unplug or power off until RKDevTool says that the download is done.

If `RKDevTool.exe` or `MiniLoaderAll.bin` is missing here, the build did not have it. Copy it into this folder.

## After flashing

- The first boot grows `/user-data` to the end of the eMMC. The images need about 19 GB, so a 32 GB eMMC is enough.
- **Set the serial number.** Every board starts with the test value in `/user-data/machine-info.json`. Change
  `serialNumber` there and reboot.

## Why "Write by Address"

The boot loader (`idbloader` at sector 64 and `uboot` at sector 16384) is not in a partition, so RKDevTool cannot find
these rows by name and stops with "not find match partition". With "Write by Address", it writes every row to the
address in its Address column.

`config.ini` sets `CLOSE_CHECK_IDB=TRUE`. Without it, RKDevTool stops after the boot loader with "IDB will be destroied
by idbloader".

## Files

| File                                   | Content                                                             |
| -------------------------------------- | ------------------------------------------------------------------- |
| `idbloader-s64-735.img`                | First part of the boot loader, for sectors 64 to 735                |
| `uboot-s16384-65535.img`               | U-Boot, for sectors 16384 to 65535                                  |
| `boot.img` ... `userdata.img`          | The four partitions, as Android sparse images                       |
| `MiniLoaderAll.bin`                    | Loader that RKDevTool starts on a board in MASKROM mode             |
| `parameter.txt`                        | Partition table for RKDevTool                                       |
| `emmc-gpt.sfdisk`                      | The same partition table for `sfdisk`                               |
| `config.cfg`, `config.ini`             | Rows and settings of RKDevTool                                      |
| `SHA256SUMS`                           | Checksums of the files: `sha256sum -c SHA256SUMS`                   |
| `EMMC-SHA256.txt`                      | Checksums of what is on the eMMC before the first boot              |
