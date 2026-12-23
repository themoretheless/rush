#!/usr/bin/env python3
"""Development aid: damages test cases for GPU kernels.   usage: damage.py DIRECTORY NUMBER SEED FILE...
Lines are left out, doubled and exchanged, numbers, types and operations are replaced by others of the same file."""
import os, random, re, sys

out, number, r = sys.argv[1], int(sys.argv[2]), random.Random(int(sys.argv[3]))
texts = [open(f).read() for f in sys.argv[4:] if os.path.getsize(f) < 9000]
os.makedirs(out, exist_ok=True)
for n in range(number):
    lines = r.choice(texts).split('\n')
    for _ in range(r.choice((1, 1, 2, 5))):
        i, j, how = r.randrange(len(lines)), r.randrange(len(lines)), r.randrange(6)
        if how == 0: del lines[i]
        elif how == 1: lines.insert(i, lines[j])
        elif how == 2: lines[i], lines[j] = lines[j], lines[i]
        else:
            what = (r'%\d+|\bb\d+', r'(?<![%\w])-?\d+', r'[a-z0-9]+(?=[. ])')[how - 3]
            a, b = list(re.finditer(what, lines[i])), re.findall(what, lines[j])
            if a:
                m = r.choice(a)
                new = r.choice(b) if b and r.random() < .6 else r.choice((('%0', 'b0', '%9999', 'b77'), ('0', '-1', '2147483648', '9223372036854775807'), ('i32', 'f64', 'v', 'ptr'))[how - 3])
                lines[i] = lines[i][:m.start()] + new + lines[i][m.end():]
        if not lines: break
    with open(os.path.join(out, f'd{n}.rir'), 'w') as f: f.write('\n'.join(lines))
