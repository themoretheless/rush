"""errors.py TASKS FOLDER LIBRARY [N]   each call of the driver fails at its first N uses, and at a late one: the program must neither crash nor
hang. It may end with status 0, 1 (a launch was reported as broken) or 101 (the task failed), and say why the first time."""
import collections, os, subprocess, sys
tasks, folder, library, n = sys.argv[1], sys.argv[2], sys.argv[3], int(sys.argv[4]) if len(sys.argv) > 4 else 3
CALLS = '''cuInit cuDeviceGet cuDeviceGetAttribute cuDeviceGetName cuDevicePrimaryCtxRetain cuCtxSetCurrent cuStreamCreate cuModuleLoadDataEx cuModuleGetFunction
cuFuncGetAttribute cuLaunchKernelEx cuMemAlloc cuMemFree cuMemHostAlloc cuMemFreeHost cuMemHostRegister cuMemHostUnregister cuMemHostGetDevicePointer
cuMemcpyHtoDAsync cuMemcpyDtoHAsync cuEventCreate cuEventRecord cuEventQuery cuEventSynchronize cuEventElapsedTime'''.split()
wrong = 0; ended = collections.Counter()
for world in ('linux', 'jetson', 'ats'):
    for call in CALLS:
        for at in [*range(1, n + 1), 25]:
            env = dict(os.environ, RUSH_CUDA_LIBRARY=library, FAKECUDA=f'world={world} fail={call}:{at}:{2 if "Alloc" in call else 719}', RUSH_MEMORY_MB='1024')
            try: r = subprocess.run([tasks, folder, 'quick'], env=env, stdin=subprocess.DEVNULL, capture_output=True, timeout=30); s = r.returncode
            except subprocess.TimeoutExpired: s = 'hangs'
            ended[s] += 1
            if s not in (0, 1, 3, 101): wrong += 1; print(f'{world} {call} {at}: {s} {r.stdout[-200:]} {r.stderr[-300:]}')
print(f'errors in assembly: {sum(ended.values())} runs, ended with {dict(ended)}, {wrong} wrong')
sys.exit(bool(wrong))
