"""Unpack the original PNG entries of the Windows icon into hicolor."""

import struct
import sys
from pathlib import Path

data = (Path(__file__).resolve().parents[2] / "src/control.ico").read_bytes()
root = Path(sys.argv[1])
reserved, kind, count = struct.unpack_from("<HHH", data)
if reserved or kind != 1:
    raise ValueError("Expected an ICO file")
for index in range(count):
    width, height, length, offset = struct.unpack_from("<BB6xII", data, 6 + 16 * index)
    frame = data[offset : offset + length]
    if not frame.startswith(b"\x89PNG\r\n\x1a\n") or len(frame) != length:
        raise ValueError("Expected a complete PNG frame")
    directory = root / f"{width or 256}x{height or 256}" / "apps"
    directory.mkdir(parents=True, exist_ok=True)
    (directory / "dell-control.png").write_bytes(frame)
