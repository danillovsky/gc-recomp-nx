"""Write the project's original PowerPC test program as a DOL."""

from pathlib import Path
import struct
import sys


if __name__ == "__main__":
    address = 0x80003100
    code = struct.pack(
        ">9I",
        0x1C630003,  # mulli r3, r3, 3
        0x38630007,  # addi  r3, r3, 7
        0x4E800020,  # blr
        # Second routine at 0x8000310c. r3 points to an input and an output word.
        0x80830000,  # lwz   r4, 0(r3)
        0x2C040000,  # cmpwi r4, 0
        0x41820008,  # beq   store
        0x38840001,  # addi  r4, r4, 1
        0x90830004,  # store: stw r4, 4(r3)
        0x4E800020,  # blr
    )
    header = bytearray(0x100)
    struct.pack_into(">I", header, 0x00, len(header))  # Text file offset
    struct.pack_into(">I", header, 0x48, address)  # Text load address
    struct.pack_into(">I", header, 0x90, len(code))  # Text size
    struct.pack_into(">I", header, 0xE0, address)  # Entry point
    Path(sys.argv[1]).write_bytes(header + code)
