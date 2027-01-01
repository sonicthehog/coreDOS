#!/usr/bin/env python3
"""Wrap the raw CoreDOS disk image in a fixed-size Microsoft VHD footer."""
from pathlib import Path
import hashlib
import struct

W = Path(__file__).resolve().parent
OUT = W.parent
raw = (OUT / "CoreDOS-2.10-600MB-FAT16.img").read_bytes()
if len(raw) % 512:
    raise SystemExit("Raw disk image must be sector aligned")

footer = bytearray(512)
footer[0:8] = b"conectix"
struct.pack_into(">I", footer, 8, 2)               # features
struct.pack_into(">I", footer, 12, 0x00010000)      # VHD format version
struct.pack_into(">Q", footer, 16, 0xFFFFFFFFFFFFFFFF)  # fixed disk: no dynamic header
struct.pack_into(">I", footer, 24, 0)              # deterministic timestamp
footer[28:32] = b"pyth"                            # creator application
struct.pack_into(">I", footer, 32, 0x00010000)     # creator version
footer[36:40] = b"Wi2k"                            # creator host OS
struct.pack_into(">Q", footer, 40, len(raw))
struct.pack_into(">Q", footer, 48, len(raw))
# Standard legacy geometry, capped to the VHD CHS maximum.
sectors = len(raw) // 512
heads, spt = 16, 63
cylinders = min(65535, sectors // (heads * spt))
struct.pack_into(">HBB", footer, 56, cylinders, heads, spt)
struct.pack_into(">I", footer, 60, 2)              # fixed disk
footer[68:84] = hashlib.sha256(raw).digest()[:16]   # deterministic UUID
footer[84] = 0                                     # saved state
checksum = (~sum(footer[:64] + footer[68:])) & 0xFFFFFFFF
struct.pack_into(">I", footer, 64, checksum)

out = OUT / "CoreDOS-2.10-600MB-FAT16.vhd"
out.write_bytes(raw + footer)
print(f"Created {out} ({out.stat().st_size} bytes, fixed VHD)")
