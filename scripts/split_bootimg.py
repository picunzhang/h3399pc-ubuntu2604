#!/usr/bin/env python3
"""Split an Android boot image (header v0) into its kernel and second (resource) parts."""
import argparse, struct

PAGE_SIZE = 2048

def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("bootimg")
    ap.add_argument("--outdir", default=".")
    args = ap.parse_args()
    data = open(args.bootimg, "rb").read()
    assert data[:8] == b"ANDROID!", "not an Android boot image"
    (kernel_size, kernel_addr, ramdisk_size, ramdisk_addr,
     second_size, second_addr, tags_addr, page_size,
     header_version, os_version) = struct.unpack_from("<10I", data, 8)
    page = page_size or PAGE_SIZE
    def pages(n):
        return (n + page - 1) // page * page
    off = page
    kernel = data[off:off + kernel_size]
    off += pages(kernel_size)
    ramdisk = data[off:off + ramdisk_size]
    off += pages(ramdisk_size)
    second = data[off:off + second_size]
    for name, blob in (("kernel", kernel), ("ramdisk", ramdisk), ("second", second)):
        if blob:
            p = f"{args.outdir}/{name}.img"
            open(p, "wb").write(blob)
            print(f"{name}: {len(blob)} bytes -> {p}")

if __name__ == "__main__":
    main()
