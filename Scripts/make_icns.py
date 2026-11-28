#!/usr/bin/env python3
"""Assemble a standard Apple .icns file directly from an .iconset directory."""
import os
import struct
import sys

CHUNKS = [
    (b"icp4", "icon_16x16.png"),       # 16x16
    (b"icp5", "icon_32x32.png"),       # 32x32
    (b"icp6", "icon_32x32@2x.png"),    # 64x64
    (b"ic07", "icon_128x128.png"),     # 128x128
    (b"ic08", "icon_256x256.png"),     # 256x256
    (b"ic09", "icon_512x512.png"),     # 512x512
    (b"ic10", "icon_512x512@2x.png"),  # 1024x1024 (512@2x)
    (b"ic11", "icon_16x16@2x.png"),    # 32x32 (16@2x)
    (b"ic12", "icon_32x32@2x.png"),    # 64x64 (32@2x)
    (b"ic13", "icon_128x128@2x.png"),  # 256x256 (128@2x)
    (b"ic14", "icon_256x256@2x.png"),  # 512x512 (256@2x)
]

def main():
    iconset_dir, out_icns = sys.argv[1], sys.argv[2]
    body = bytearray()
    for tag, fname in CHUNKS:
        path = os.path.join(iconset_dir, fname)
        if not os.path.exists(path):
            continue
        with open(path, "rb") as f:
            data = f.read()
        body += tag + struct.pack(">I", 8 + len(data)) + data
    total = 8 + len(body)
    with open(out_icns, "wb") as f:
        f.write(b"icns" + struct.pack(">I", total) + body)

if __name__ == "__main__":
    main()
