#!/usr/bin/env python3
import argparse
import os
import struct
import uuid
import zlib


SECTOR_SIZE = 512
PARTITION_ENTRY_COUNT = 128
PARTITION_ENTRY_SIZE = 128
FIRST_USABLE_LBA = 2048


def guid_bytes(value: uuid.UUID) -> bytes:
    return value.bytes_le


def utf16_name(name: str) -> bytes:
    encoded = name.encode("utf-16le")
    return encoded[:72].ljust(72, b"\0")


def crc32(data: bytes) -> int:
    return zlib.crc32(data) & 0xFFFFFFFF


def make_header(
    current_lba: int,
    backup_lba: int,
    first_usable_lba: int,
    last_usable_lba: int,
    entries_lba: int,
    entries_crc: int,
    disk_guid: uuid.UUID,
) -> bytes:
    header_size = 92
    header = bytearray(SECTOR_SIZE)
    struct.pack_into("<8sIIIIQQQQ16sQIII", header, 0,
                     b"EFI PART",
                     0x00010000,
                     header_size,
                     0,
                     0,
                     current_lba,
                     backup_lba,
                     first_usable_lba,
                     last_usable_lba,
                     guid_bytes(disk_guid),
                     entries_lba,
                     PARTITION_ENTRY_COUNT,
                     PARTITION_ENTRY_SIZE,
                     entries_crc)
    checksum = crc32(header[:header_size])
    struct.pack_into("<I", header, 16, checksum)
    return bytes(header)


def create_image(path: str, size_bytes: int, label: str) -> None:
    total_lbas = size_bytes // SECTOR_SIZE
    if total_lbas < FIRST_USABLE_LBA + 64:
        raise ValueError("Image is too small for a GPT partition")

    last_lba = total_lbas - 1
    first_usable = FIRST_USABLE_LBA
    last_usable = last_lba - 33

    disk_guid = uuid.uuid4()
    part_guid = uuid.uuid4()
    # Linux filesystem data GUID. Android init only needs the PARTLABEL here.
    part_type = uuid.UUID("0fc63daf-8483-4772-8e79-3d69d8477de4")

    entries = bytearray(PARTITION_ENTRY_COUNT * PARTITION_ENTRY_SIZE)
    struct.pack_into("<16s16sQQQ72s", entries, 0,
                     guid_bytes(part_type),
                     guid_bytes(part_guid),
                     first_usable,
                     last_usable,
                     0,
                     utf16_name(label))
    entries_crc = crc32(entries)

    primary_header = make_header(
        current_lba=1,
        backup_lba=last_lba,
        first_usable_lba=first_usable,
        last_usable_lba=last_usable,
        entries_lba=2,
        entries_crc=entries_crc,
        disk_guid=disk_guid,
    )
    backup_entries_lba = last_lba - 32
    backup_header = make_header(
        current_lba=last_lba,
        backup_lba=1,
        first_usable_lba=first_usable,
        last_usable_lba=last_usable,
        entries_lba=backup_entries_lba,
        entries_crc=entries_crc,
        disk_guid=disk_guid,
    )

    protective_mbr = bytearray(SECTOR_SIZE)
    protective_mbr[446] = 0x00
    protective_mbr[450] = 0xEE
    struct.pack_into("<I", protective_mbr, 454, 1)
    struct.pack_into("<I", protective_mbr, 458, min(total_lbas - 1, 0xFFFFFFFF))
    protective_mbr[510:512] = b"\x55\xAA"

    with open(path, "wb") as out:
        out.truncate(size_bytes)
        out.seek(0)
        out.write(protective_mbr)
        out.seek(SECTOR_SIZE)
        out.write(primary_header)
        out.seek(SECTOR_SIZE * 2)
        out.write(entries)
        out.seek(SECTOR_SIZE * backup_entries_lba)
        out.write(entries)
        out.seek(SECTOR_SIZE * last_lba)
        out.write(backup_header)


def parse_size(value: str) -> int:
    suffixes = {"K": 1024, "M": 1024 ** 2, "G": 1024 ** 3}
    upper = value.upper()
    if upper[-1] in suffixes:
        return int(upper[:-1]) * suffixes[upper[-1]]
    return int(value)


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--path", required=True)
    parser.add_argument("--size", default="16M")
    parser.add_argument("--label", required=True)
    parser.add_argument("--force", action="store_true")
    args = parser.parse_args()

    if os.path.exists(args.path) and not args.force:
        with open(args.path, "rb") as existing:
            existing.seek(SECTOR_SIZE)
            if existing.read(8) == b"EFI PART":
                return 0

    create_image(args.path, parse_size(args.size), args.label)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
