"""Set up the pinned Switch sysroot for cross-compilation on macOS."""

import hashlib
import json
from pathlib import Path
import subprocess


TOOLS = Path(".tools")
REPOSITORY = "devkitpro/devkita64"
LAYER = "b2f3045807c45c9d139a20198447fec2b501ccf05f057ff97561d56a80621b8d"
SDK_PATHS = (
    "opt/devkitpro/libnx",
    "opt/devkitpro/devkitA64/aarch64-none-elf/include",
    "opt/devkitpro/devkitA64/aarch64-none-elf/lib/pic",
    "opt/devkitpro/devkitA64/lib/gcc/aarch64-none-elf/15.2.0/pic",
)


def matches(path, expected):
    if not path.is_file():
        return False
    with path.open("rb") as source:
        return hashlib.file_digest(source, "sha256").hexdigest() == expected


def download(url, path, expected, headers=()):
    partial = path.with_suffix(path.suffix + ".part")
    try:
        subprocess.run(
            ["curl", "-fsSL", "--retry", "2", *headers, "-o", str(partial), url],
            check=True,
        )
        if not matches(partial, expected):
            raise ValueError(f"SHA-256 mismatch for {path.name}")
        partial.replace(path)
    finally:
        partial.unlink(missing_ok=True)


if __name__ == "__main__":
    header = TOOLS / "lz4.h"
    header_sha = "26b82efc53d1570f3b54eef02e9c4764c1ad374ff03cac04e2ced5ea4d4c552f"
    if not matches(header, header_sha):
        download("https://raw.githubusercontent.com/lz4/lz4/v1.10.0/lib/lz4.h", header, header_sha)

    sdk = TOOLS / "switch-sdk"
    stamp = sdk / f".{LAYER}"
    if not stamp.is_file():
        archive = TOOLS / "dkp-switch-layer.tar.gz"
        if not matches(archive, LAYER):
            token_url = f"https://auth.docker.io/token?service=registry.docker.io&scope=repository:{REPOSITORY}:pull"
            token = json.loads(subprocess.check_output(["curl", "-fsSL", token_url]))["token"]
            layer_url = f"https://registry-1.docker.io/v2/{REPOSITORY}/blobs/sha256:{LAYER}"
            download(layer_url, archive, LAYER, ("-H", f"Authorization: Bearer {token}"))
        sdk.mkdir(exist_ok=True)
        subprocess.run(["bsdtar", "-xf", str(archive), "-C", str(sdk), *SDK_PATHS], check=True)
        stamp.touch()
