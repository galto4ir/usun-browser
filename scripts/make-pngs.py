"""Writes N small, different PNG images into a folder (the Library benchmark's downloads)."""
import struct
import sys
import zlib

def png(path, seed, side=96):
    rows = b"".join(
        b"\x00" + b"".join(bytes(((x * 3 + seed * 17) % 256, (y * 3) % 256, (seed * 40) % 256)) for x in range(side))
        for y in range(side))
    def chunk(kind, data):
        return struct.pack(">I", len(data)) + kind + data + struct.pack(">I", zlib.crc32(kind + data) & 0xFFFFFFFF)
    header = struct.pack(">IIBBBBB", side, side, 8, 2, 0, 0, 0)
    with open(path, "wb") as out:
        out.write(b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", header) + chunk(b"IDAT", zlib.compress(rows)) + chunk(b"IEND", b""))

folder, count = sys.argv[1], int(sys.argv[2])
for i in range(1, count + 1):
    png(f"{folder}/image-{i}.png", i)
