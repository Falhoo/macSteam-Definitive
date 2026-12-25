#!/usr/bin/env python3
"""Patch a copy of OnlineFix's wdapp.exe so Wine's msxml6 can load its XSD.

Usage: patch-wdapp.py <wdapp.exe> <output.exe> [--redirect-kernel32]

Changes, byte-for-byte, preserving the file size:
  1. In the embedded MicrosoftGame.config XSD, removes the two unsupported
     regex constructs (`\\x01-\\x1f`, negative lookahead `(?!...)`, `\\b`) and
     rewrites the pattern that referenced ST_FileNameCharSet so its text is
     still a valid XSD pattern. The patched schema is shorter, so the rest of
     the schema is shifted left inside the same embedded resource slot and
     padded with spaces; nothing after the XSD is moved.
  2. Optional `--redirect-kernel32`: renames the KERNEL32.dll import string to
     gdk_shim.dll so wdapp calls the shim's OpenPackageInfoByFullName,
     GetPackageApplicationIds, ClosePackageInfo and GetApplicationUserModelId
     exports (Wine has none of the first three).

Run wdapp with:
  wdapp_patched.exe register <game-folder>
(<game-folder> holds MicrosoftGame.config, logos and the executable).
"""
import sys

KERNEL32 = b"KERNEL32.dll\x00"
SHIM = b"gdk_shim.dll\x00"

# Schema edits as (old, new) byte replacements. Each new text is <= old so
# the schema can be left-shifted in place.
EDITS = [
    (b'value="[^&lt;&gt;&quot;:%\\|\\?\\*\\x01-\\x1f]+"',
     b'value="[^&lt;&gt;&quot;:%\\|\\?\\*]+"'),
    (b'value="(?!.*\\.\\.)[ A-Za-z0-9_\\.\\\\/-]+"',
     b'value="[ A-Za-z0-9_\\.\\\\/-]+"'),
    (b'value="\\bms-resource:.{1,256}"',
     b'value="ms-resource:.{1,256}"'),
    (b'value="[^\\x01-\\x1f]+"',
     b'value="[^&lt;&gt;&quot;]+"'),
]


def patch_schema(data: bytes) -> bytes:
    start = data.find(b"<?xml")
    end = data.find(b"</xs:schema>", start)
    if start < 0 or end < 0:
        raise SystemExit("embedded XSD not found in wdapp.exe")
    end += len(b"</xs:schema>")
    schema = data[start:end]
    for old, new in EDITS:
        if old not in schema:
            raise SystemExit(f"expected XSD pattern missing: {old!r}")
        schema = schema.replace(old, new)
    # Shorter schema is written back into the same slot, padded with spaces
    # before the NUL terminator that follows the schema.
    slot_end = data.find(b"\x00", end)
    if slot_end < 0:
        slot_end = end
    if len(schema) > slot_end - start:
        raise SystemExit("patched schema grew past its slot")
    out = bytearray(data)
    out[start:slot_end] = schema + b" " * (slot_end - start - len(schema))
    return bytes(out)


def main() -> None:
    args = [a for a in sys.argv[1:] if not a.startswith("--")]
    flags = [a for a in sys.argv[1:] if a.startswith("--")]
    if len(args) != 2:
        raise SystemExit(__doc__)
    src, dst = args
    data = open(src, "rb").read()
    if data.find(KERNEL32) < 0:
        raise SystemExit("KERNEL32.dll import name not found")
    patched = patch_schema(data)
    if "--redirect-kernel32" in flags:
        patched = patched.replace(KERNEL32, SHIM)
    if len(patched) != len(data):
        raise SystemExit("patched binary changed size")
    open(dst, "wb").write(patched)
    print(f"wrote {dst} ({len(patched)} bytes)")


if __name__ == "__main__":
    main()
