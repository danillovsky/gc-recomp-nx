"""Cross-check the NRO header and its mapped segments against the ELF."""

from pathlib import Path
import struct
import sys


def require(condition, reason):
    if not condition:
        raise ValueError(reason)


def verify(elf, nro):
    require(elf[:7] == b"\x7fELF\x02\x01\x01", "expected little-endian ELF64")
    kind, machine = struct.unpack_from("<HH", elf, 0x10)
    require((kind, machine) == (3, 183), "expected an AArch64 PIE")
    phoff = struct.unpack_from("<Q", elf, 0x20)[0]
    phsize, phcount = struct.unpack_from("<HH", elf, 0x36)
    headers = [struct.unpack_from("<IIQQQQQQ", elf, phoff + n * phsize) for n in range(phcount)]
    loads = [header for header in headers if header[0] == 1]
    require([header[1] for header in loads] == [5, 4, 6], "unexpected ELF load segments")

    require(nro[0x8:0x14] == b"HOMEBREWNRO0", "missing NRO start or signature")
    mod_offset = struct.unpack_from("<I", nro, 4)[0]
    require(nro[mod_offset:mod_offset + 4] == b"MOD0", "missing libnx MOD0")
    image_size = struct.unpack_from("<I", nro, 0x18)[0]
    next_offset = 0
    for index, (_, _, file_offset, address, _, file_size, _, _) in enumerate(loads):
        offset, size = struct.unpack_from("<II", nro, 0x20 + index * 8)
        require(offset == address == next_offset, "NRO segment offset differs from ELF")
        require(size == ((file_size + 4095) & ~4095), "incorrect NRO segment size")
        header_size = 0x80 if index == 0 else 0
        require(
            nro[offset + header_size:offset + file_size]
            == elf[file_offset + header_size:file_offset + file_size],
            "NRO segment content differs from ELF",
        )
        next_offset += size
    require(image_size == next_offset, "incorrect NRO image size")
    require(nro[image_size:image_size + 4] == b"ASET", "missing NRO asset header")
    nacp_offset, nacp_size = struct.unpack_from("<QQ", nro, image_size + 0x18)
    require(nacp_size == 0x4000 and image_size + nacp_offset + nacp_size <= len(nro),
            "missing application metadata")


if __name__ == "__main__":
    elf_path, nro_path = map(Path, sys.argv[1:])
    verify(elf_path.read_bytes(), nro_path.read_bytes())
    print(f"PASS ARM64 ELF / NRO0 / MOD0 / ASET: {nro_path} ({nro_path.stat().st_size} bytes)")
