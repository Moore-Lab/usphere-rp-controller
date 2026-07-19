#!/usr/bin/env python3
# Convert a Vivado .bit to a byte-swapped .bin for the Zynq FPGA Manager.
import struct, sys
bit, out = sys.argv[1], sys.argv[2]
d = open(bit, 'rb').read()
i = 0
l = struct.unpack('>H', d[i:i+2])[0]; i += 2 + l      # field 0: magic
i += 2                                                # field: 0x0001
for _ in range(4):                                    # fields a,b,c,d (key+len16+data)
    i += 1
    l = struct.unpack('>H', d[i:i+2])[0]; i += 2 + l
assert d[i:i+1] == b'e', "expected 'e' field at %d, got %r" % (i, d[i:i+1])
i += 1
n = struct.unpack('>I', d[i:i+4])[0]; i += 4          # field e: key+len32+raw bitstream
raw = d[i:i+n]
raw += b'\x00' * ((-len(raw)) % 4)
sw = bytearray(len(raw))
for j in range(0, len(raw), 4):
    sw[j:j+4] = raw[j:j+4][::-1]                      # byte-swap each 32-bit word
open(out, 'wb').write(sw)
# sanity: byte-swapped sync word 0xAA995566 -> 66 55 99 AA should appear early
print("raw bitstream: %d bytes -> byte-swapped .bin: %d bytes" % (n, len(sw)))
print("sync word 0x66 55 99 aa present:", b'\x66\x55\x99\xaa' in sw[:200])
