#!/usr/bin/env python3
"""Collect the tablet's kernel netconsole stream (UDP 9999)."""
import socket, sys, time, datetime

sock = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
sock.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
sock.bind(("0.0.0.0", 9999))
sock.settimeout(5)

out = open("/tmp/mipad2/work/netconsole.log", "ab", buffering=0)
print("listening on udp/9999 -> /tmp/mipad2/work/netconsole.log", flush=True)
while True:
    try:
        data, addr = sock.recvfrom(65535)
    except socket.timeout:
        continue
    ts = datetime.datetime.now().strftime("%H:%M:%S")
    for line in data.decode("utf-8", "replace").splitlines():
        out.write(f"[{ts}] {line}\n".encode())
    print(f"[{ts}] <{len(data)} bytes from {addr[0]}>", flush=True)
