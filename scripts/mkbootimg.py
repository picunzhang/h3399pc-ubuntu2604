#!/usr/bin/env python3
"""Minimal Android boot image (header v0) packer for Rockchip RK3399 (H3399PC).

Replicates the layout of the vendor boot.img:
  page_size=2048, kernel_addr=0x10008000, second_addr=0x10f00000,
  tags_addr=0x10000100, no ramdisk.
"""
import argparse, hashlib, os, struct

MAGIC = b"ANDROID!"
PAGE_SIZE = 2048
KERNEL_ADDR = 0x10008000
RAMDISK_ADDR = 0x11000000
SECOND_ADDR = 0x10F00000
TAGS_ADDR = 0x10000100


def pad(data: bytes) -> bytes:
    rem = len(data) % PAGE_SIZE
    return data if rem == 0 else data + b"\0" * (PAGE_SIZE - rem)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--kernel", required=True)
    ap.add_argument("--second", default=None, help="second stage (Rockchip resource.img)")
    ap.add_argument("--cmdline", default="")
    ap.add_argument("--out", required=True)
    args = ap.parse_args()

    kernel = open(args.kernel, "rb").read()
    second = open(args.second, "rb").read() if args.second else b""

    # id: sha1 over kernel + page padding + ramdisk(pad) + second(pad)
    h = hashlib.sha1()
    h.update(pad(kernel))
    h.update(pad(second))
    boot_id = h.digest().ljust(32, b"\0")

    hdr = bytearray(PAGE_SIZE)
    hdr[0:8] = MAGIC
    struct.pack_into(
        "<10I", hdr, 8,
        len(kernel), KERNEL_ADDR,
        0, RAMDISK_ADDR,
        len(second), SECOND_ADDR,
        TAGS_ADDR, PAGE_SIZE,
        0, 0,  # header_version, os_version
    )
    name = b""
    hdr[48:64] = name.ljust(16, b"\0")
    cmd = args.cmdline.encode()
    assert len(cmd) < 512
    hdr[64:64 + len(cmd)] = cmd
    hdr[576:608] = boot_id

    with open(args.out, "wb") as f:
        f.write(hdr)
        f.write(pad(kernel))
        f.write(pad(second))


if __name__ == "__main__":
    main()
