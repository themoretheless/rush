# python3 apng.py FILE COUNT FPS   reads an animated PNG by its specification and writes the hash of each picture; every number and checksum has to be right
import hashlib, struct, sys, zlib
d = open(sys.argv[1], 'rb').read(); assert d[:8] == b'\x89PNG\r\n\x1a\n'; i = 8; seq = 0; frames = []; names = []
while i < len(d):
    n, k = struct.unpack('>I4s', d[i:i + 8]); b = d[i + 8:i + 8 + n]; assert struct.unpack('>I', d[i + 8 + n:i + 12 + n])[0] == zlib.crc32(k + b), 'checksum'; i += 12 + n; names.append(k)
    if k == b'IHDR': w, h, bits, kind = struct.unpack('>IIBB', b[:10]); px = {2: 3, 6: 4}[kind]
    if k == b'acTL': count, plays = struct.unpack('>II', b)
    if k == b'fcTL':
        s, fw, fh, x, y, num, den, dispose, blend = struct.unpack('>IIIIIHHBB', b); assert (s, fw, fh, x, y, num, den, dispose, blend) == (seq, w, h, 0, 0, 1, int(sys.argv[3]), 0, 0); seq += 1; frames.append(b'')
    if k == b'IDAT': assert len(frames) == 1; frames[-1] += b
    if k == b'fdAT': assert struct.unpack('>I', b[:4])[0] == seq and len(frames) > 1; seq += 1; frames[-1] += b[4:]
assert names[:2] == [b'IHDR', b'acTL'] and names[-1] == b'IEND' and count == len(frames) == int(sys.argv[2]) and plays == 0
for f in frames:
    r = zlib.decompress(f); l = w * px; assert len(r) == h * (l + 1); up = bytearray(l); out = b''
    for y in range(h):
        t, row = r[y * (l + 1)], bytearray(r[y * (l + 1) + 1:(y + 1) * (l + 1)])
        for x in range(l):
            a, b, c = row[x - px] if x >= px else 0, up[x], up[x - px] if x >= px else 0; p = a + b - c
            row[x] = (row[x] + (0, a, b, (a + b) // 2, min((abs(p - a), 0, a), (abs(p - b), 1, b), (abs(p - c), 2, c))[2])[t]) & 255
        out += row; up = row
    print(hashlib.md5(out).hexdigest())
