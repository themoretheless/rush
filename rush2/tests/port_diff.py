"""Compare two Rush 2 compilers on deterministic inputs. Use their embedded std."""
from pathlib import Path
import random
import subprocess
import sys
import tempfile


def compare(src, expected_count):
    outputs = [subprocess.check_output([exe, src], timeout=60) for exe in compilers]
    if outputs[0] != outputs[1] or len(outputs[0].splitlines()) != expected_count:
        raise ValueError(f'{src.name}: different results or wrong result count')


def decimals(src):
    rng = random.Random(314159)
    for _ in range(10):
        values = []
        for _ in range(1000):
            n = rng.randint(2, 15)
            digits = ''.join(str(rng.randrange(10)) for _ in range(n))
            j = rng.randrange(1, n)
            values.append(digits[:j] + '.' + digits[j:])
        with src.open('w') as f:
            print('fn main() {', file=f)
            for ty, bits in [('f64', 'u64'), ('f32', 'u32')]:
                print(f'let a{ty}: [{ty}] = [' + ','.join(values) + ']', file=f)
                print(f'for x in a{ty} {{ print({bits}.from_bits(x)) }}', file=f)
            print('}', file=f)
        compare(src, 2000)
    print('20000 floating bit patterns matched')


def periods(src):
    rng = random.Random(222)
    for _ in range(5):
        with src.open('w') as f:
            for i in range(20):
                d = rng.choice([2, 3, 4, 5, 7, 8, 12, 16, 19, 64, 127, 251, 256, 257])
                a = rng.choice([1, 2, 7, 16, 27, 64, 10**18])
                b = rng.randrange(16)
                term = rng.choice(['1', 'v'])
                op = rng.choice(['==', '!='])
                print(f'fn test{i}(lo: int, n: int) -> int {{ mut s = 91; for i in lo..n {{'
                      f' let v = i *% {a} +% {b}; if v % {d} {op} 0 {{ s = s +% {term} }} }}; s }}', file=f)
            print('fn main() { for lo in [-3,0,1,7,11,45] { for n in [45,46,99,128,255,257,1000] {', file=f)
            for i in range(20):
                print(f'print(test{i}(lo,n))', file=f)
            print('} } }', file=f)
        compare(src, 840)
    print('4200 periodic results matched')


if __name__ == '__main__':
    before, after = sys.argv[1:]
    compilers = [Path(before).resolve(), Path(after).resolve()]
    with tempfile.TemporaryDirectory() as folder:
        decimals(Path(folder) / 'digits.rush')
        periods(Path(folder) / 'cases.rush')
