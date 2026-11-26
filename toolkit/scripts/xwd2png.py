#!/usr/bin/env python3
"""Convert an X window dump (xwd) to PNG using only the standard library.

Usage:  xwd2png.py in.xwd out.png

Handles the TrueColor/24-32bpp formats produced by `xwd -root` on the Mi Pad 2.
"""
import struct
import sys
import zlib


def read_xwd(path):
    with open(path, "rb") as fh:
        data = fh.read()
    if len(data) < 100:
        raise SystemExit("file too small to be an XWD dump")

    (header_size, file_version, pixmap_format, pixmap_depth, pixmap_width,
     pixmap_height, xoffset, byte_order, bitmap_unit, bitmap_bit_order,
     bitmap_pad, bits_per_pixel, bytes_per_line) = struct.unpack(
        ">13I", data[:52])

    if file_version != 7:
        raise SystemExit("unexpected XWD version %d" % file_version)
    if bits_per_pixel not in (8, 16, 24, 32):
        raise SystemExit("unsupported bits_per_pixel %d" % bits_per_pixel)

    ncolors = struct.unpack(">I", data[76:80])[0]
    window_name_size = struct.unpack(">I", data[80:84])[0]
    window_name = data[84:84 + window_name_size].rstrip(b"\0").decode(
        "utf-8", "replace")

    # header_size already includes the 100 byte fixed part and the window
    # name, so start the pixel data after it and the colormap entries
    offset = max(header_size, 100 + window_name_size)
    if ncolors:
        # XWD color entries are 12 bytes each (pixel, red, green, blue, flags)
        offset += ncolors * 12

    pixels = data[offset:offset + bytes_per_line * pixmap_height]
    if len(pixels) < bytes_per_line * pixmap_height:
        raise SystemExit("truncated pixel data")

    return {
        "width": pixmap_width,
        "height": pixmap_height,
        "bpp": bits_per_pixel,
        "row_bytes": bytes_per_line,
        "pixels": pixels,
        "name": window_name,
    }


def to_rgb(img):
    w, h = img["width"], img["height"]
    bpp = img["bpp"]
    row = img["row_bytes"]
    px = img["pixels"]
    out = bytearray(w * h * 3)
    for y in range(h):
        base = y * row
        for x in range(w):
            p = base + x * (bpp // 8)
            if bpp == 32:
                b, g, r = px[p], px[p + 1], px[p + 2]
            elif bpp == 24:
                b, g, r = px[p], px[p + 1], px[p + 2]
            elif bpp == 16:
                v = px[p] | (px[p + 1] << 8)
                r = ((v >> 11) & 0x1f) << 3
                g = ((v >> 5) & 0x3f) << 2
                b = (v & 0x1f) << 3
            else:
                r = g = b = px[p]
            o = (y * w + x) * 3
            out[o] = r
            out[o + 1] = g
            out[o + 2] = b
    return bytes(out), w, h


def write_png(path, rgb, w, h):
    raw = bytearray()
    stride = w * 3
    for y in range(h):
        raw.append(0)
        raw += rgb[y * stride:(y + 1) * stride]

    def chunk(tag, payload):
        return (struct.pack(">I", len(payload)) + tag + payload
                + struct.pack(">I", zlib.crc32(tag + payload) & 0xffffffff))

    png = b"\x89PNG\r\n\x1a\n"
    png += chunk(b"IHDR", struct.pack(">IIBBBBB", w, h, 8, 2, 0, 0, 0))
    png += chunk(b"IDAT", zlib.compress(bytes(raw), 6))
    png += chunk(b"IEND", b"")
    with open(path, "wb") as fh:
        fh.write(png)


def main():
    if len(sys.argv) != 3:
        raise SystemExit("usage: %s in.xwd out.png" % sys.argv[0])
    img = read_xwd(sys.argv[1])
    rgb, w, h = to_rgb(img)
    write_png(sys.argv[2], rgb, w, h)
    print("%s -> %s (%dx%d, %dbpp)" % (img["name"], sys.argv[2], w, h,
                                       img["bpp"]))


if __name__ == "__main__":
    main()
