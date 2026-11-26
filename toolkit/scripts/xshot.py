#!/usr/bin/env python3
"""Capture the X root window to a PNG file (no ImageMagick needed).

Usage:  xshot.py out.png [WIDTHxHEIGHT]
"""
import sys

import gi

gi.require_version("Gdk", "3.0")
gi.require_version("GdkPixbuf", "2.0")
from gi.repository import Gdk, GdkPixbuf  # noqa: E402


def main():
    if len(sys.argv) < 2:
        raise SystemExit("usage: %s out.png" % sys.argv[0])

    Gdk.init([])
    root = Gdk.get_default_root_window()
    if root is None:
        raise SystemExit("no root window (is DISPLAY set?)")

    width = root.get_width()
    height = root.get_height()
    if len(sys.argv) > 2 and "x" in sys.argv[2]:
        width, height = (int(v) for v in sys.argv[2].split("x"))

    pixbuf = Gdk.pixbuf_get_from_window(root, 0, 0, width, height)
    if pixbuf is None:
        raise SystemExit("pixbuf_get_from_window failed")

    if (pixbuf.get_width(), pixbuf.get_height()) != (width, height):
        pixbuf = pixbuf.scale_simple(
            width, height, GdkPixbuf.InterpType.BILINEAR)

    pixbuf.savev(sys.argv[1], "png", [], [])
    print("%s %dx%d" % (sys.argv[1], pixbuf.get_width(), pixbuf.get_height()))
    return 0


if __name__ == "__main__":
    sys.exit(main())
