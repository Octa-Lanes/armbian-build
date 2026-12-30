#!/usr/bin/env python3
"""Split an Octimus-Steam image into the files that RKDevTool writes to the eMMC.

Every address and size comes from the partition table of the image.
"""
import hashlib
import json
import re
import struct
import subprocess
import sys
from datetime import datetime
from pathlib import Path

SECTOR = 512
BLOCK = 4096
MAX_DATA_BLOCKS = 16384  # per chunk, 64 MiB
PARTITIONS = ["boot", "recovery", "rootfs", "userdata"]
BOOTLOADER = [("idbloader", "idbloader-s64-735.img", 64, 735), ("uboot", "uboot-s16384-65535.img", 16384, 65535)]


def run(*command):
	return subprocess.run(command, check=True, capture_output=True, text=True, env={"LC_ALL": "C", "PATH": "/usr/sbin:/usr/bin:/sbin:/bin"}).stdout


def read_sectors(image, first, last):
	image.seek(first * SECTOR)
	return image.read((last - first + 1) * SECTOR)


def free_ranges(image_path, offset, blocks):
	"""Free blocks of an ext4 filesystem as [first, last] pairs, from its own block bitmaps."""
	ranges = []
	info = run("dumpe2fs", f"{image_path}?offset={offset}")
	if f"\nBlock size:               {BLOCK}\n" not in info or f"\nBlock count:              {blocks}\n" not in info:
		sys.exit(f"unexpected filesystem at offset {offset} of {image_path}")
	# The lines of the block groups are indented, the total in the summary is not.
	for line in re.findall(r"^  Free blocks: (.*)$", info, re.MULTILINE):
		for item in filter(None, line.split(", ")):
			first, _, last = item.partition("-")
			ranges.append((int(first), int(last or first)))
	return ranges


def chunks(free, blocks):
	"""(is_data, first block, number of blocks) for the whole partition."""
	position = 0
	for first, last in sorted(free) + [(blocks, blocks)]:
		while position < first:
			count = min(first - position, MAX_DATA_BLOCKS)
			yield True, position, count
			position += count
		if first < blocks:
			yield False, first, last - first + 1
			position = last + 1


def merge_skips(items):
	merged = []
	for is_data, first, count in items:
		if merged and not is_data and not merged[-1][0]:
			merged[-1] = (False, merged[-1][1], merged[-1][2] + count)
		else:
			merged.append((is_data, first, count))
	return merged


def write_sparse(image, image_path, start, sectors, target):
	"""Write an Android sparse image with all blocks that are in use, including those that only hold zeros:
	an erased eMMC does not have to read as zero. Returns a hash of the partition with its free blocks as zeros."""
	blocks = sectors * SECTOR // BLOCK
	parts = merge_skips(chunks(free_ranges(image_path, start * SECTOR, blocks), blocks))
	digest = hashlib.sha256()
	zeros = bytes(BLOCK * 256)
	with open(target, "wb") as out:
		out.write(struct.pack("<IHHHHIIII", 0xED26FF3A, 1, 0, 28, 12, BLOCK, blocks, len(parts), 0))
		for is_data, first, count in parts:
			if is_data:
				out.write(struct.pack("<HHII", 0xCAC1, 0, count, 12 + count * BLOCK))
				image.seek(start * SECTOR + first * BLOCK)
				data = image.read(count * BLOCK)
				out.write(data)
				digest.update(data)
			else:
				out.write(struct.pack("<HHII", 0xCAC3, 0, count, 12))
				for done in range(0, count, 256):
					digest.update(zeros[: min(256, count - done) * BLOCK])
	return digest.hexdigest()


def rkdevtool_config(rows):
	"""config.cfg of RKDevTool 3.x: a header and one record of 610 bytes for each row."""
	now = datetime.now()
	stamp = (now.year, now.month, now.isoweekday() % 7, now.day, now.hour, now.minute, now.second, now.microsecond // 1000)
	data = struct.pack("<4sH8HBIH", b"CFG", 29, *stamp, len(rows), 29, 610)
	for name, path, address, size in rows:
		data += struct.pack("<H80s511sQBIB3x", 610, name.encode("utf-16le"), (".\\" + path).encode("utf-16le"), size, 0, address, 1)
	return data


def main():
	image_path, kit, kernel = Path(sys.argv[1]), Path(sys.argv[2]), sys.argv[3]
	table = json.loads(run("sfdisk", "--json", str(image_path)))["partitiontable"]
	partitions = {partition["name"]: partition for partition in table["partitions"]}
	if table["label"] != "gpt" or [partition["name"] for partition in table["partitions"]] != PARTITIONS:
		sys.exit(f"unexpected partition table in {image_path}")

	rows = [("loader", "MiniLoaderAll.bin", 0, 0), ("parameter", "parameter.txt", 0, 0)]
	hashes = []
	with open(image_path, "rb") as image:
		for name, file_name, first, last in BOOTLOADER:
			data = read_sectors(image, first, last)
			if not data.strip(b"\0"):
				sys.exit(f"there is no {name} at sector {first} of {image_path}")
			(kit / file_name).write_bytes(data)
			hashes.append(f"{hashlib.sha256(data).hexdigest()}  /dev/mmcblk0 sectors {first}-{last}")
			rows.append((name, file_name, first, last - first + 1))
		# The file names promise where the boot loader ends, so nothing may follow.
		if read_sectors(image, 736, 16383).strip(b"\0"):
			sys.exit("the idbloader is larger than sectors 64-735")

		for name in PARTITIONS:
			start, size = partitions[name]["start"], partitions[name]["size"]
			digest = write_sparse(image, image_path, start, size, kit / f"{name}.img")
			hashes.append(f"{digest}  /dev/mmcblk0p{PARTITIONS.index(name) + 1} first {size} sectors, free blocks as zeros")
			rows.append((name, f"{name}.img", start, 0xFFFFFFFF if name == "userdata" else size))
	(kit / "EMMC-SHA256.txt").write_text("\n".join(hashes) + "\n")

	mtdparts = ",".join(
		(f"-@0x{partition['start']:08x}({name}:grow)" if name == "userdata" else f"0x{partition['size']:08x}@0x{partition['start']:08x}({name})")
		for name, partition in partitions.items()
	)
	parameter = [
		"FIRMWARE_VER: 1.0",
		"MACHINE_MODEL: RK3576",
		"MACHINE_ID: 007",
		"MANUFACTURER: RK3576",
		"MAGIC: 0x5041524B",
		"ATAG: 0x00200800",
		"MACHINE: 0xffffffff",
		"CHECK_MASK: 0x80",
		"PWR_HLD: 0,0,A,0,1",
		"TYPE: GPT",
		"GROW_ALIGN: 0",
		f"CMDLINE: mtdparts=:{mtdparts}",
		*(f"uuid:{name}={partition['uuid'].lower()}" for name, partition in partitions.items()),
	]
	(kit / "parameter.txt").write_text("\n".join(parameter) + "\n")

	# Without the end of the disk and the size of userdata, sfdisk fills any eMMC with it.
	sfdisk = run("sfdisk", "--dump", str(image_path)).replace(str(image_path), "/dev/mmcblk0p").replace("device: /dev/mmcblk0p", "device: /dev/mmcblk0")
	sfdisk = re.sub(r"^last-lba:.*\n", "", sfdisk, flags=re.MULTILINE)
	sfdisk = re.sub(r"size= *\d+, (?=.*name=\"userdata\")", "", sfdisk)
	(kit / "emmc-gpt.sfdisk").write_text(sfdisk)

	(kit / "config.cfg").write_bytes(rkdevtool_config(rows))
	source = Path(__file__).parent
	(kit / "config.ini").write_text((source / "config.ini").read_text(encoding="utf-8"), encoding="utf-16", newline="\r\n")
	readme = (source / "README.md").read_text(encoding="utf-8")
	(kit / "README.md").write_text(readme.replace("@KERNEL@", kernel).replace("@DATE@", f"{datetime.now():%Y-%m-%d}"), encoding="utf-8")

	sums = []
	for path in sorted(path for path in kit.rglob("*") if path.is_file()):
		with open(path, "rb") as file:
			sums.append(f"{hashlib.file_digest(file, 'sha256').hexdigest()}  {path.relative_to(kit)}")
	(kit / "SHA256SUMS").write_text("\n".join(sums) + "\n")


if __name__ == "__main__":
	main()
