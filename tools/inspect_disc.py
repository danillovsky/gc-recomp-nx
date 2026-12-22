"""Read GameCube disc identity and SHA-256 from one image in a local archive."""

import hashlib
from pathlib import Path
import subprocess
import sys


def inspect_archive(archive):
    members = subprocess.check_output(["bsdtar", "-tf", str(archive)], text=True).splitlines()
    images = [member for member in members if member.lower().endswith((".iso", ".gcm"))]
    if len(images) != 1:
        raise ValueError(f"expected one disc image, found {len(images)}")

    with archive.open("rb") as source:
        archive_sha = hashlib.file_digest(source, "sha256").hexdigest()
    command = ["bsdtar", "-xOf", str(archive), "--", images[0]]
    with subprocess.Popen(command, stdout=subprocess.PIPE) as extractor:
        header = extractor.stdout.read(0x440)
        image_sha = hashlib.sha256(header)
        image_size = len(header)
        for chunk in iter(lambda: extractor.stdout.read(1024 * 1024), b""):
            image_sha.update(chunk)
            image_size += len(chunk)
        if extractor.wait():
            raise subprocess.CalledProcessError(extractor.returncode, command)

    if len(header) < 0x440 or header[0x1C:0x20] != b"\xc2\x33\x9f\x3d":
        raise ValueError("missing GameCube disc signature")
    print(f"Member: {images[0]}")
    print(f"Game ID: {header[:6].decode('ascii')}")
    print(f"Disc: {header[6] + 1} (index {header[6]}), revision: {header[7]}")
    title = header[0x20:0x60].split(b"\0", 1)[0].decode("ascii", "replace")
    print(f"Disc title: {title}")
    if header[0x200:0x204] == b"NKIT":
        print(f"NKit signature: {header[0x200:0x208].decode('ascii', 'replace')}")
    print(f"Image: {image_size} bytes, SHA-256 {image_sha.hexdigest()}")
    print(f"Archive: {archive.stat().st_size} bytes, SHA-256 {archive_sha}")


if __name__ == "__main__":
    inspect_archive(Path(sys.argv[1]).resolve(strict=True))
