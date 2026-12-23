"""errors.py PLAYER LIBRARY   lets each call of the driver fail in turn and looks whether the launcher says so

What must hold for every error: the player ends, results are right unless a launch or a wait has reported the error with a
message, and nothing stays behind on the card, except when the driver itself refuses to go on or to take something back.
"""
import os, re, subprocess, sys, concurrent.futures as cf
from pathlib import Path

HERE = Path(__file__).parent
NAMES = '''cuInit cuDriverGetVersion cuDeviceGetCount cuDeviceGet cuDeviceGetAttribute cuDeviceTotalMem cuDevicePrimaryCtxSetFlags
cuDevicePrimaryCtxRetain cuCtxSetCurrent cuModuleLoadDataEx cuModuleGetFunction cuFuncGetAttribute cuLaunchKernelEx cuStreamCreate
cuStreamSynchronize cuStreamQuery cuMemAlloc cuMemFree cuMemHostAlloc cuMemFreeHost cuMemHostRegister cuMemHostUnregister
cuMemHostGetDevicePointer cuMemcpyHtoDAsync cuMemcpyDtoHAsync cuModuleUnload cuStreamDestroy cuDevicePrimaryCtxRelease'''.split()
BACK = {'cuMemFree', 'cuMemFreeHost', 'cuModuleUnload', 'cuStreamDestroy', 'cuDevicePrimaryCtxRelease', 'cuMemHostUnregister'}
SUMS = {'b 0': 4950, 'c 0': 5050, 'b 524288': 14950}
WAITS = {'1': 0, '2': 0}


def look(lines, name):
    """The mistakes in what the player printed"""
    bad, told, k = [], False, 0
    while k < len(lines):
        line, after = lines[k], lines[k + 1] if k + 1 < len(lines) else ''
        k += 1
        if not line.startswith('> '): continue
        w = line[2:].split()
        if w[0] in ('open', 'kernel', 'go', 'wait'):
            m = re.match(r'  (open|kernel|launch|ended) (-?\d+)(.*)', after)
            if not m: bad.append('no answer to ' + line); continue
            status = int(m[2])
            wrong = status < 0 or status == 2 and w[0] != 'kernel'
            if wrong:
                told = True
                if 'CUDA: ' not in m[3] or len(m[3]) < 30: bad.append('no message: ' + after)
        elif w[0] == 'sum' and not told:
            want = SUMS[w[1] + ' ' + w[2]]
            if after.strip() != str(want): bad.append(f'{line}: {after.strip()} instead of {want} and no error reported')
    last = lines[-1]
    m = re.search(r'objects (.*)', last)
    if not m: return bad + ['it did not come to its end: ' + last]
    left = [int(x) for x in m[1].split()]
    lost = any('does not work for this program' in l for l in lines)      # then the driver takes everything back at the end
    if any(left[:5]) and name not in BACK and not lost: bad.append('left behind: ' + last.strip())
    return bad


def one(job):
    name, n, code, total = job
    env = {**os.environ, 'FAKECUDA': f'world={"jetson" if total == "0" else "linux"} total={total if total != "0" else "8G"} fail={name}:{n}:{code}'}
    r = subprocess.run([sys.argv[1], sys.argv[2], HERE / 'errors.txt', HERE / 'kernels.rir'], env=env, stdin=subprocess.DEVNULL, capture_output=True, text=True, timeout=60)
    lines = r.stdout.rstrip('\n').split('\n')
    bad = look(lines, name)
    if r.returncode != 0 or r.stderr: bad.append(f'exit code {r.returncode} {r.stderr[:200]}')
    return job, bad, 'error' if any('CUDA: cu' in l for l in lines) else 'quiet'


jobs = [(name, n, code, total) for name in NAMES for n in (1, 2, 3, 5, 8) for code in (1, 2, 719) for total in ('8G', '5M', '0')]
wrong = told = 0
with cf.ThreadPoolExecutor(4) as pool:
    for job, bad, kind in pool.map(one, jobs):
        told += kind == 'error'
        if bad:
            wrong += 1
            if wrong <= int(sys.argv[3]) if len(sys.argv) > 3 else 5: print(*job, '|', '; '.join(bad)[:400])
print(f'errors: {len(jobs)} runs, {told} with a message of the driver, {wrong} wrong')
sys.exit(wrong > 0)
