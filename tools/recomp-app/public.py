#!/usr/bin/env python3
"""Prepares the staged app for publication (tools/recomp-app/build.sh, APP_PUBLIC=1).

Two things a build made on a developer's machine carries and a published one must not:
  - the cover a port's NRO shows in the Homebrew Menu (art of the game): the NRO's asset
    section is written again without the icon, the program itself untouched;
  - folders of the machine that built it, kept in programs as strings (a default path of a
    configuration, __FILE__ of a library): each such string is replaced, in place and at the
    same length, by its tail inside the project.
Stops with an error if the builder's home folder or user name is still there afterwards.

    python3 -I tools/recomp-app/public.py "APP/Contents"
"""
import os
import re
import struct
import sys
from pathlib import Path

# The home folder of whoever builds, and its name alone.
USER = os.path.basename(os.path.expanduser("~")).encode()
HOME = re.compile(re.escape(os.path.expanduser("~").encode()) + rb"[^\x00\n\"']*")


def strip_nro_icon(path: Path) -> str:
    data = path.read_bytes()
    if data[0x10:0x14] != b"NRO0":
        raise SystemExit(f"{path.name}: not an NRO")
    size = struct.unpack_from("<I", data, 0x18)[0]
    if data[size:size + 4] != b"ASET":
        return "no asset section"
    version = struct.unpack_from("<I", data, size + 4)[0]
    (icon_at, icon_size, nacp_at, nacp_size, romfs_at, romfs_size) = struct.unpack_from("<6Q", data, size + 8)
    if icon_size == 0:
        return "no icon"
    nacp = data[size + nacp_at:size + nacp_at + nacp_size]
    romfs = data[size + romfs_at:size + romfs_at + romfs_size]
    header = struct.pack("<4sI6Q", b"ASET", version, 0, 0, 0x38 if nacp else 0, len(nacp),
                         0x38 + len(nacp) if romfs else 0, len(romfs))
    path.write_bytes(data[:size] + header + nacp + romfs)
    return f"icon of {icon_size} bytes removed"


def tail(text: bytes) -> bytes:
    for mark in (b"/.tools/", b"/third_party/"):
        if mark in text:
            return text.rsplit(mark, 1)[1]
    for mark in (b"/tools/", b"/ports/", b"/src/"):
        if mark in text:
            return mark[1:] + text.rsplit(mark, 1)[1]
    return text.rsplit(b"/", 1)[1]


def scrub(path: Path) -> int:
    data = path.read_bytes()
    count = 0

    def replace(match):
        nonlocal count
        count += 1
        new = tail(match.group(0))
        return new + b"\0" * (len(match.group(0)) - len(new))

    cleaned = HOME.sub(replace, data)
    if count:
        assert len(cleaned) == len(data)
        path.write_bytes(cleaned)
    return count


def main() -> None:
    contents = Path(sys.argv[1])
    files = [f for f in sorted(contents.rglob("*")) if f.is_file() and "_CodeSignature" not in f.parts]
    for nro in (f for f in files if f.suffix == ".nro"):
        print(f"{nro.name}: {strip_nro_icon(nro)}")
    for file in files:
        found = scrub(file)
        if found:
            print(f"{file.relative_to(contents)}: {found} machine path(s) replaced")
    left = [f for f in files if HOME.search(f.read_bytes()) or USER in f.read_bytes()]
    if left:
        raise SystemExit("still naming a home folder: " + ", ".join(str(f.relative_to(contents)) for f in left))
    print("no home folder named in the app")


if __name__ == "__main__":
    main()
