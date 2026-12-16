#!/usr/bin/env python3
"""
Generate a 128-byte EDID v1.3 binary with up to 4 Detailed Timing Descriptors (DTDs)
for NVIDIA Xorg `ConnectedMonitor` + `CustomEDID` headless setups.

Default 4 modes (60 Hz):
  1. 1920x1080 (preferred, standard 1080p physical monitor fallback)
  2. 1920x990  (1080p maximized RustDesk viewport)
  3. 2560x1486 (2560x1600@150% maximized RustDesk viewport)
  4. 2560x1600 (native 16:10 high-DPI display)
"""

import argparse
import math
import struct
from pathlib import Path
from typing import List, Tuple

# Verified DTDs: (pclk_10khz, hact, hbl, vact, vbl, hso, hsw, vso, vsw, flags)
DEFAULT_DTDS: List[Tuple[int, int, int, int, int, int, int, int, int, int]] = [
    (14850, 1920, 280, 1080, 45, 88, 44, 4, 5, 0x1E),  # 1920x1080@60.00Hz CEA
    (12700, 1920, 160, 990, 29, 48, 32, 3, 10, 0x1A),  # 1920x990@59.92Hz CVT-RB
    (24925, 2560, 160, 1486, 43, 48, 32, 3, 10, 0x1A), # 2560x1486@59.93Hz CVT-RB
    (26850, 2560, 160, 1600, 46, 48, 32, 3, 6, 0x1A),  # 2560x1600@59.97Hz CVT-RB
]


def cvt_rb_timing(width: int, height: int, refresh: float = 60.0) -> Tuple[int, int, int, int, int, int, int, int, int, int]:
    """Compute a CVT Reduced Blanking v1 DTD tuple for an arbitrary WxH@Hz mode."""
    hbl = 160
    hso = 48
    hsw = 32
    vso = 3
    vsw = 10
    min_vblank_us = 460.0
    h_period_est = ((1_000_000.0 / refresh) - min_vblank_us) / height
    vbl = max(14, int(math.floor(min_vblank_us / h_period_est)) + 1)
    pclk_hz = (width + hbl) * (height + vbl) * refresh
    # CVT clock step is 0.25 MHz -> 25 units of 10 kHz
    pclk_10khz = int(round(pclk_hz / 250_000.0)) * 25
    return (pclk_10khz, width, hbl, height, vbl, hso, hsw, vso, vsw, 0x1A)


def encode_dtd(
    pclk_10khz: int,
    hact: int,
    hbl: int,
    vact: int,
    vbl: int,
    hso: int,
    hsw: int,
    vso: int,
    vsw: int,
    flags: int,
    h_mm: int = 527,
    v_mm: int = 306,
) -> bytes:
    dtd = bytearray(18)
    struct.pack_into("<H", dtd, 0, pclk_10khz)
    dtd[2] = hact & 0xFF
    dtd[3] = hbl & 0xFF
    dtd[4] = (((hact >> 8) & 0x0F) << 4) | ((hbl >> 8) & 0x0F)
    dtd[5] = vact & 0xFF
    dtd[6] = vbl & 0xFF
    dtd[7] = (((vact >> 8) & 0x0F) << 4) | ((vbl >> 8) & 0x0F)
    dtd[8] = hso & 0xFF
    dtd[9] = hsw & 0xFF
    dtd[10] = ((vso & 0x0F) << 4) | (vsw & 0x0F)
    dtd[11] = (
        (((hso >> 8) & 0x03) << 6)
        | (((hsw >> 8) & 0x03) << 4)
        | (((vso >> 4) & 0x03) << 2)
        | ((vsw >> 4) & 0x03)
    )
    dtd[12] = h_mm & 0xFF
    dtd[13] = v_mm & 0xFF
    dtd[14] = (((h_mm >> 8) & 0x0F) << 4) | ((v_mm >> 8) & 0x0F)
    dtd[15] = 0
    dtd[16] = 0
    dtd[17] = flags
    return bytes(dtd)


def build_edid(dtds: List[Tuple[int, int, int, int, int, int, int, int, int, int]]) -> bytes:
    if not (1 <= len(dtds) <= 4):
        raise ValueError("EDID base block supports between 1 and 4 DTDs")

    edid = bytearray(128)
    # Header
    edid[0:8] = b"\x00\xff\xff\xff\xff\xff\xff\x00"
    # Manufacturer "VSC", product 0x0001, serial 1, week 1, year 2026
    edid[8:10] = struct.pack(">H", ((ord("V") - 64) << 10) | ((ord("S") - 64) << 5) | (ord("C") - 64))
    struct.pack_into("<H", edid, 10, 0x0001)
    struct.pack_into("<I", edid, 12, 1)
    edid[16] = 1
    edid[17] = 2026 - 1990
    # EDID v1.3
    edid[18] = 1
    edid[19] = 3
    # Digital input, 53cm x 31cm, gamma 2.2, RGB color + preferred timing bit
    edid[20] = 0x80
    edid[21] = 53
    edid[22] = 31
    edid[23] = 120
    edid[24] = 0x0A
    # Standard sRGB chromaticity coordinates
    edid[25:35] = bytes([0xEE, 0x91, 0xA3, 0x54, 0x4C, 0x99, 0x26, 0x0F, 0x50, 0x54])
    # Established timings: none; Standard timings: unused (0x01 0x01)
    edid[38:54] = b"\x01\x01" * 8

    for idx in range(4):
        offset = 54 + idx * 18
        if idx < len(dtds):
            edid[offset : offset + 18] = encode_dtd(*dtds[idx])
        else:
            # Dummy descriptor (0x10)
            edid[offset : offset + 18] = b"\x00\x00\x00\x10" + b"\x00" * 14

    edid[126] = 0  # Extension block count
    edid[127] = (256 - (sum(edid[:127]) % 256)) % 256
    return bytes(edid)


def parse_mode_arg(spec: str) -> Tuple[int, int, int, int, int, int, int, int, int, int]:
    parts = spec.lower().split("@")
    wh = parts[0].split("x")
    if len(wh) != 2:
        raise argparse.ArgumentTypeError(f"Invalid mode '{spec}', expected WxH or WxH@Hz")
    w, h = int(wh[0]), int(wh[1])
    hz = float(parts[1]) if len(parts) > 1 else 60.0
    if (w, h) == (1920, 1080) and abs(hz - 60.0) < 0.1:
        return DEFAULT_DTDS[0]
    return cvt_rb_timing(w, h, hz)


def main() -> None:
    parser = argparse.ArgumentParser(
        description="Generate a 128-byte EDID v1.3 file with up to 4 modes for NVIDIA CustomEDID."
    )
    parser.add_argument(
        "-o",
        "--output",
        type=Path,
        default=Path("edid-4modes.bin"),
        help="Output EDID binary path (default: ./edid-4modes.bin)",
    )
    parser.add_argument(
        "--mode",
        action="append",
        type=parse_mode_arg,
        help="Custom mode WxH[@Hz] (repeat up to 4 times; defaults to 1920x1080, 1920x990, 2560x1486, 2560x1600)",
    )
    args = parser.parse_args()

    dtds = args.mode if args.mode else DEFAULT_DTDS
    blob = build_edid(dtds)
    args.output.write_bytes(blob)

    print(f"Wrote {len(blob)}-byte EDID to {args.output} (checksum sum%256={sum(blob) % 256}):")
    for idx, d in enumerate(dtds, start=1):
        pclk_hz = d[0] * 10_000
        hz = pclk_hz / ((d[1] + d[2]) * (d[3] + d[4]))
        tag = " (preferred)" if idx == 1 else ""
        print(f"  #{idx}: {d[1]}x{d[3]}@{hz:.2f}Hz ({pclk_hz / 1e6:.2f} MHz){tag}")


if __name__ == "__main__":
    main()
