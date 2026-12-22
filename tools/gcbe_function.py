#!/usr/bin/env python3
"""Prints the ARM64 code a translation cache (GAZE69.gcbe) holds for one game function.

    python3 -I tools/gcbe_function.py build/run/cache/GAZE69.gcbe 80051aa4 [lines]

Without an address it prints the totals: guest bytes, host bytes and their ratio.
"""
import os, struct, subprocess, sys, tempfile

blob = open(sys.argv[1], 'rb').read()
magic, version, flags, translator = struct.unpack_from('<4I', blob, 0)
count, imports, relocs, code_size, functions, _, _, code, _ = struct.unpack_from('<9I', blob, 44)
entries = [struct.unpack_from('<4I', blob, functions + 16 * i) for i in range(count)]
guest = sum(end - start for start, end, _, _ in entries)
host = sum(size for _, _, _, size in entries)
print(f'flags {flags}, translator {translator}: {count} functions, guest {guest} bytes, host {host} bytes, ratio {host / guest:.2f}')
if len(sys.argv) < 3: sys.exit(0)
address = int(sys.argv[2], 16)
lines = int(sys.argv[3]) if len(sys.argv) > 3 else 80
for start, end, offset, size in entries:
    if not start <= address < end: continue
    print(f'{start:08x}-{end:08x}: {(end - start) // 4} guest instructions, {size // 4} host instructions')
    with tempfile.TemporaryDirectory() as work:
        raw, source, obj = (os.path.join(work, n) for n in ('f.bin', 'f.s', 'f.o'))
        open(raw, 'wb').write(blob[code + offset:code + offset + size])
        open(source, 'w').write(f'.text\n.incbin "{raw}"\n')
        subprocess.run(['clang', '-c', '-target', 'arm64-apple-macos', source, '-o', obj], check=True)
        text = subprocess.run(['xcrun', 'llvm-objdump', '-d', '--no-show-raw-insn', obj], capture_output=True, text=True).stdout
    print('\n'.join(text.splitlines()[5:5 + lines]))
    break
else:
    print(f'no function holds {address:08x}')
