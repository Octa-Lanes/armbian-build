> **This repository is used exclusively to build the Octimus-I and Octimus-Steam system images by Octalanes.**  
> It is not intended for general-purpose Armbian image builds.

## Repository Scope

**This repository:**
- Builds the official **Octimus-I** and **Octimus-Steam production OS images**
- Includes Octimus specific kernel patches, device trees, and resources

**This repository does NOT:**
- Document end-user device setup (available in internal Confluence documentation)
- Provide application-level deployment guides (available in internal Confluence documentation)

## Purpose - Octimus-I Image Build System

The **Armbian Linux Build Framework** based on **Debian** or **Ubuntu**,
customized specifically for **Octimus-I** by **Octalanes**.

The toolchain builds a fully customized system image, including:

- Custom Linux kernel
- Bootloader selection and customization
- Root filesystem generation
- Filesystem layout and compression
- Additional drivers, overlays, and device trees

## Getting started

Clone the repository:
```bash
git clone git@github.com:Octa-Lanes/armbian-build.git
```

Enter the repository:
```bash
cd armbian-build
```

Build the image for a board:
```bash
./compile.sh octimus-i
./compile.sh octimus-steam
```

One command selects every build option and asks no questions. The image it makes already contains the Octimus
partitions, packages, users, application and settings. No script has to be run after the build or on the board, and
no setup question appears at the first login.

| Board         | Config                                  | Steps                                                       |
| ------------- | --------------------------------------- | ----------------------------------------------------------- |
| Octimus-I     | `userpatches/config-octimus-i.conf`     | `userpatches/extensions/octimus-i/`                         |
| Octimus-Steam | `userpatches/config-octimus-steam.conf` | The same, and `userpatches/extensions/octimus-steam/`       |

Octimus-Steam is Octimus-I with another device tree overlay, RS232 on `ttyS0` and `ttyS1`, Wi-Fi on SDIO (the USB
drivers are blocked), Bluetooth on `ttyS2` and boot messages only on the display. Its build also makes a flash kit for
RKDevTool. Builds for other boards do not use any of this.

Any Armbian option can be added to the command and wins over the config, for example `CPUTHREADS=6` to use fewer CPU
threads, or `KERNEL_BTF=no` when memory is short.

### What the build needs

- **User data archive.** `user-data.tar.gz` (2.7 GB) holds the SVT application. If it is not there, the build
  downloads it to `userpatches/extensions/octimus-i/resources/user-data.tar.gz`, which git ignores. A broken download
  is resumed by the next build. To use your own archive, put it at that path before the build. It is also available at
  <https://8lanes.sgp1.digitaloceanspaces.com/hope-resource/user-data.tar.gz>.
- **Passwords.** The first build writes random passwords for `root` and `sun108` to
  `userpatches/octimus-i.passwords`, which git ignores, and every later build uses them again. To choose the passwords,
  write the file before the build:
  ```text
  root:the-root-password
  sun108:the-sun108-password
  ```
  Keep this file: it is the only copy of the passwords. Every board flashed with the image has the same ones, so
  change them with `passwd` on a board that needs its own.
- **RKDevTool**, only for the Octimus-Steam flash kit. It is not in this public repository. Copy `RKDevTool.exe`,
  `Language` and `bin` to `userpatches/extensions/octimus-steam/rkdevtool/`, which git ignores. Without it, the build
  still writes the rest of the kit and warns that RKDevTool is missing.
- **Internet access**, for the Ubuntu, Kodmai (`hope-apt.8lanes.co`), NodeSource and npm packages.

### Settings that Armbian normally asks for

The time zone is `Asia/Bangkok`. To change it, set `OCTIMUS_TIMEZONE` in `userpatches/config-octimus-i.conf`, which
both boards use, or add it to the command:
```bash
./compile.sh octimus-i OCTIMUS_TIMEZONE=Asia/Singapore
```

The locale is `en_US.UTF-8`, the keyboard layout is US and the shell is bash. The user is `sun108`, and the desktop
logs in as this user automatically.

### Browser version

Chromium stays at version 135, also when `apt upgrade` runs on the machine. This also means that the browser gets no
security updates, so use it only for trusted pages. To move to another version, change
`userpatches/extensions/octimus-i/files/chromium.pref` and the check for that version in `octimus-i.sh`.

### Serial number: set it on every machine

**The serial number in `machine-info.json` is a test value (`TEST-OCTIMUSI-OS-00`), and every board flashed with the
image starts with it.** The Kodmai updater uses it to identify the machine to the server. On each machine, set
`serialNumber`, and the other fields that differ, in `/user-data/machine-info.json`, then reboot.

To build with other values, edit `userpatches/extensions/octimus-i/resources/machine-info.json` before the build.

### Flash the Octimus-I image

The image is in `output/images/`, with its checksum in a `.sha` file next to it. It is not compressed.

Write it to an SD card or eMMC of 32 GB or more with [balenaEtcher](https://etcher.balena.io/), or on Linux with the
command below. **`dd` erases the disk you name, so check the name with `lsblk` first.**
```bash
sudo dd if=output/images/<image>.img of=/dev/<disk> bs=4M conv=fsync status=progress
```

### Flash Octimus-Steam

The build writes the kit to `output/images/octimus-steam-armbian-flash-<date>/`. Copy the folder to a Windows PC and
follow the `README.md` in it. The kit fits an eMMC of 32 GB or more. The normal image is also in `output/images/`, for
an SD card.

### Partitions

SD and eMMC can hold the same image at the same time. The board uses the root, boot and user data partitions of the
one it booted from.

| Partition | Label      | Mounted at   | Content                                             |
| --------- | ---------- | ------------ | --------------------------------------------------- |
| 1         | `boot`     | `/boot`      | Kernel, device trees, `hopeEnv.txt`; read-only      |
| 2         | `recovery` | not mounted  | Empty                                               |
| 3         | `rootfs`   | `/`          | System                                              |
| 4         | `userdata` | `/user-data` | `/home`, `/root` and the Octimus-I resources        |

### First boot

Nobody has to log in. The board starts the desktop as `sun108`, and NGINX, `sun108-api` (with pm2) and the Kodmai
updater start as normal services, as on every later boot. The updater runs at boot and every 10 minutes, so without a
network it simply tries again later.

Only one step runs once: growing the user data partition to the size of the storage. Watch it with:
```bash
journalctl -b -u octimus-i-grow-user-data
```

If it is interrupted or fails, it is repeated, at the latest on the next boot. To check the other services:
```bash
systemctl status pm2-root nginx kodmai-sw-updater.timer
journalctl -b -u kodmai-sw-updater
sudo pm2 list
```

### Not tested on a real board

The images were built and checked, but not started on real hardware yet. Check these on the first board of each type:

- it boots from SD and from eMMC, also with the same image on both
- display, touch, boot logo, sound, network, GPIO and the kiosk
- the user data partition grows to the size of the storage
- the Kodmai updater reaches its server with the serial number of the machine
- Octimus-Steam: flashing the kit with RKDevTool, Wi-Fi, Bluetooth, RS232, both Ethernet ports and USB

## Build Host Requirements

- **Supported Architectures:** `x86_64`, `aarch64`, `riscv64`
- **System:** VM, container, or bare-metal with:
  - **≥ 8GB RAM** (less with `KERNEL_BTF=no`)
  - **~60GB disk space**
- **Operating System:**
  - Armbian / Ubuntu 24.04 (Noble) for native builds
  - Any Docker-capable Linux for containerized setup
- **Windows:** Windows 10/11 with WSL2 running Armbian / Ubuntu 24.04
- **Access:** Superuser rights (`sudo` or `root`)
- **Important:** Keep your system up-to-date - outdated tools (e.g., Docker) can cause issues.
