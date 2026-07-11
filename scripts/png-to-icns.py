#!/usr/bin/env python3
"""Build a modern ICNS container from a standard macOS iconset."""

from pathlib import Path
import struct
import sys


CHUNKS = (
    (b"icp4", "icon_16x16.png"),
    (b"icp5", "icon_32x32.png"),
    (b"icp6", "icon_32x32@2x.png"),
    (b"ic07", "icon_128x128.png"),
    (b"ic08", "icon_256x256.png"),
    (b"ic09", "icon_512x512.png"),
    (b"ic10", "icon_512x512@2x.png"),
)


def main() -> None:
    if len(sys.argv) != 3:
        raise SystemExit("Usage: png-to-icns.py <iconset> <output.icns>")

    iconset = Path(sys.argv[1])
    output = Path(sys.argv[2])
    payload = bytearray()

    for chunk_type, filename in CHUNKS:
        data = (iconset / filename).read_bytes()
        payload.extend(chunk_type)
        payload.extend(struct.pack(">I", len(data) + 8))
        payload.extend(data)

    output.parent.mkdir(parents=True, exist_ok=True)
    output.write_bytes(b"icns" + struct.pack(">I", len(payload) + 8) + payload)


if __name__ == "__main__":
    main()
