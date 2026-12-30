"""macOS: python3 bench/compare_port.py BEFORE_RUSH AFTER_RUSH (embedded std)."""
from hashlib import sha256
from pathlib import Path
import json
import re
from statistics import median
import subprocess
import sys
import tempfile

ROOT = Path(__file__).resolve().parent
CASES = ['gap 58 0', 'wide 359 0', 'top 80000 32', 'top 80000 1024',
         'random 150000 1024', 'sort 80000 0', 'map 65000 0', 'map 130000 0',
         'find 500000 180', 'replace 500000 0', 'period 100000000',
         'period_count 100000000', 'dedup 1000000 0', 'packed 5000000',
         'joins 80000', 'masked 1000000', 'hex 16384', 'base64 16384', 'decimal']


def measure(cmd):
    r = subprocess.run(['/usr/bin/time', '-l', *cmd], check=True,
                       capture_output=True, timeout=30)
    counters = [int(re.search(rb'(\d+)\s+' + label, r.stderr)[1])
                for label in (b'instructions retired', b'cycles elapsed',
                              b'peak memory footprint')]
    return r.stdout, counters


def compare(work, compilers):
    source = (ROOT / 'port.rush').read_text()
    old = work / 'uncached.rush'
    old.write_text(source.replace('sort_by_cached_key', 'sort_by_key').replace(
        'values.dedup_in_place()', 'values = values.dedup().collect()'))
    (work / 'joins.rush').write_text((ROOT / 'joins.rush').read_text().replace(
        'let rows = join.inner(a, b, |i| i, |i| i / 2)', """let groups = b.group_by(|i| i / 2)
    mut rows = List<(int, int)>()
    for x in a {
        if let Some(matches) = groups.get(x) {
            for y in matches { rows.push((x, y)) }
        }
    }"""))
    (work / 'masked.rush').write_text((ROOT / 'masked.rush').read_text().replace(
        'let mask = BitSet.mask(data, |v| v % 127 == 0)',
        'let mask: List<bool> = data.map(|v| v % 127 == 0).collect()').replace(
        'let out = mask.compact(data)', """mut out = List<int>()
        for (j, keep) in mask.enumerate() { if keep { out.push(data[j]) } }"""))
    (work / 'codec_port.rush').write_text((ROOT / 'codec_port.rush').read_text().replace(
        'let written = if', 'out = if').replace('decode_into(text, mut out)', 'decode(text)').replace(
        '+% written', '+% out.len()'))
    literals = work / 'literals.rush'
    fields = ','.join(f'{i}.1234567' for i in range(20000))
    literals.write_text('fn main() { let x: [f64] = [' + fields + ']; print(x.len()) }')
    for j, compiler in enumerate(compilers):
        for name in ('port', 'period', 'period_count', 'packed', 'joins', 'masked', 'codec_port'):
            src = old if j == 0 and name == 'port' else ROOT / (name + '.rush')
            if j == 0 and name == 'packed':
                src = ROOT / 'unpacked.rush'
            if j == 0 and name in ('joins', 'masked', 'codec_port'):
                src = work / (name + '.rush')
            subprocess.run([compiler, 'build', src, '-o', work / f'{name}{j}'], check=True)
    for case in CASES:
        ref = None
        samples = [[], []]
        for i in range(10):
            for j in (i % 2, 1 - i % 2):
                key, *args = case.split()
                if key == 'decimal':
                    cmd = [compilers[j], 'check', literals]
                elif key in ('hex', 'base64'):
                    cmd = [work / f'codec_port{j}', key, *args]
                elif key.startswith('period') or key in ('packed', 'joins', 'masked'):
                    cmd = [work / f'{key}{j}', *args]
                else:
                    cmd = [work / f'port{j}', key, *args]
                output, metrics = measure(cmd)
                if ref is None:
                    ref = output
                if ref != output:
                    raise ValueError(f'output mismatch in {case}')
                if i:
                    samples[j].append(metrics)
        print(json.dumps(dict(case=case, stdout_sha256=sha256(ref).hexdigest(),
                              medians=[[median(x) for x in zip(*side)] for side in samples],
                              samples=samples)), flush=True)


if __name__ == '__main__':
    before, after = sys.argv[1:]
    with tempfile.TemporaryDirectory() as folder:
        compare(Path(folder), [Path(before).resolve(), Path(after).resolve()])
