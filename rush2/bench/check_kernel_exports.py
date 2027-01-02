"""Compare the Rush 1 registry with the Mach-O runtime archive. Run in rush2."""
import collections
from pathlib import Path
import re
import subprocess
import sys

registry = re.findall(r'\| `rush_([^`]+)` \|', Path('docs/port-kernels.md').read_text())
math = re.findall(r'^\s+RUSH_MATH (\w+),', Path('../src/kernels/math_functions.inc').read_text(), re.M)
if len(set(registry)) != 83 or len(registry) != 83 or len(set(math)) != 26:
    sys.exit('registry or math function list changed')
registry.remove('math_$0')
registry.extend('math_' + name for name in math)
symbols = subprocess.check_output(['nm', '-gU', sys.argv[1]], text=True)
counts = collections.Counter(re.findall(r' [TS] _rk_(\w+)$', symbols, re.M))
bad = [n for n in registry if counts[n] != 1]
if bad:
    sys.exit(f'Missing or duplicate symbols: {bad}')
print(f'83 declarations, {len(registry)} distinct exports')
