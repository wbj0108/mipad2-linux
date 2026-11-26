#!/usr/bin/env python3
"""Build an Android boot image (v0 header) for fastboot flashing.

Layout: header page | kernel | ramdisk, each page aligned.
"""
import hashlib
import struct
import sys

PAGE = 2048


def align(n: int) -> int:
    return (n + PAGE - 1) // PAGE * PAGE


def build(kernel_path: str, ramdisk_path: str, out_path: str, cmdline: str,
          name: str = "mipad2-linux") -> None:
    kernel = open(kernel_path, "rb").read()
    ramdisk = open(ramdisk_path, "rb").read()

    cmd = cmdline.encode()
    if len(cmd) > 511:
        raise SystemExit(f"cmdline too long: {len(cmd)} bytes (max 511)")
    ident = hashlib.sha1((name + cmdline).encode()).digest()[:20]
    ident = ident + b"\0" * (32 - len(ident))

    header = b"ANDROID!"
    header += struct.pack("<10I",
                          len(kernel), 0x10008000,   # kernel_size, kernel_addr
                          len(ramdisk), 0x11000000,  # ramdisk_size, ramdisk_addr
                          0, 0,                     # second_size, second_addr
                          0x10000100,               # tags_addr
                          PAGE,                     # page_size
                          0,                        # dt_size
                          0)                        # unused
    header += name.encode()[:16].ljust(16, b"\0")
    header += cmd.ljust(512, b"\0")
    header += ident
    header = header.ljust(align(len(header)), b"\0")

    with open(out_path, "wb") as fh:
        fh.write(header)
        fh.write(kernel)
        fh.write(b"\0" * (align(len(kernel)) - len(kernel)))
        fh.write(ramdisk)
        fh.write(b"\0" * (align(len(ramdisk)) - len(ramdisk)))

    print(f"kernel   {len(kernel):>12,} bytes")
    print(f"ramdisk  {len(ramdisk):>12,} bytes")
    print(f"cmdline  {cmdline}")
    print(f"-> {out_path} ({align(len(header)) + align(len(kernel)) + align(len(ramdisk)):,} bytes)")


if __name__ == "__main__":
    build(sys.argv[1], sys.argv[2], sys.argv[3], sys.argv[4])
