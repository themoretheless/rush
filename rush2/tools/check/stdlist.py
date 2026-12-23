# stdlist.py: messages about the whole library, bodies included, each with its line of source. Reads only
import subprocess, glob
import os
W = os.path.abspath(os.path.dirname(__file__) + '/../..') + '/'
files = sorted(p[len(W):] for p in glob.glob(W + 'std/**/*.rush', recursive=True))
out = subprocess.run([W + 'build/checktest', '-m', '-l'] + files, cwd=W, capture_output=True, stdin=subprocess.DEVNULL, timeout=60).stdout.decode()
lines = [l for l in out.splitlines() if l.startswith('error')]
print(len(lines), 'messages')
for l in lines:
    _, code, at, text = l.split(' ', 3)
    f, n = at.split(':')[:2]
    print(code, at, text[:110], '|', open(W + f).read().split('\n')[int(n) - 1].strip()[:150])
