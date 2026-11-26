#!/usr/bin/env python3
"""Strip the Authenticode signature from a PE/COFF image.

Sets the Certificate Table data-directory entry to zero and truncates the
file at the certificate table offset, producing an unsigned but otherwise
byte-identical PE image.
"""
import struct
import sys

SECURITY_DIR_INDEX = 4


def strip(src: str, dst: str) -> None:
    with open(src, "rb") as fh:
        data = bytearray(fh.read())

    if data[:2] != b"MZ":
        raise SystemExit(f"{src}: not an MZ image")
    pe = struct.unpack_from("<I", data, 0x3C)[0]
    if data[pe:pe + 4] != b"PE\0\0":
        raise SystemExit(f"{src}: no PE signature at 0x{pe:X}")
    opt = pe + 24
    magic = struct.unpack_from("<H", data, opt)[0]
    if magic == 0x20B:
        dd = opt + 0x70          # PE32+ data directories
    elif magic == 0x10B:
        dd = opt + 0x60          # PE32 data directories
    else:
        raise SystemExit(f"{src}: unknown optional header magic 0x{magic:X}")

    entry = dd + SECURITY_DIR_INDEX * 8
    cert_off, cert_size = struct.unpack_from("<II", data, entry)
    machine = struct.unpack_from("<H", data, pe + 4)[0]

    if cert_off == 0:
        print(f"{src}: already unsigned")
        with open(dst, "wb") as fh:
            fh.write(data)
        return

    data[entry:entry + 8] = b"\0" * 8
    if 0 < cert_off < len(data):
        del data[cert_off:]

    with open(dst, "wb") as fh:
        fh.write(data)

    print(f"{src}: machine=0x{machine:04X} magic=0x{magic:03X} "
          f"cert@{cert_off}+{cert_size} -> {dst} ({len(data)} bytes)")


if __name__ == "__main__":
    strip(sys.argv[1], sys.argv[2])
