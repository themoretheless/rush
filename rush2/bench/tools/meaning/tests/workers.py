#!/usr/bin/env python3
"""Does anything of workers.py stay behind? Each case runs in a program of its own that hands a pipe to every worker and to
everything the workers start; the pipe ends when the last of them has ended."""
import os
import select
import signal
import subprocess
import sys
import threading
import time
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent.parent))
import workers  # noqa: E402


def busy(_):
    while True:
        pass


def deadlock(_):
    threading.Event().wait()


def in_a_thread(_):         # as the interpreter: the main thread waits for a thread that never ends
    t = threading.Thread(target=busy, args=(0,))
    t.start()
    t.join()


def other_program(_):       # a program that a worker has started and waits for
    subprocess.Popen(["/usr/bin/tail", "-f", "/dev/null"], pass_fds=[PIPE]).wait()


def fails(_):
    raise ValueError("a mistake in a job")


def quick(x):
    return x * x


def late(job, why):
    return why


def workers_of_its_own(_):  # with a higher limit than the worker itself has
    return list(workers.run(quick, range(3), late, 300))


def busy_workers_of_its_own(_):
    return list(workers.run(busy, range(3), late, 300))


# name: job, number of jobs, limit, quiet, signal for the caller or None when it ends by itself, what it prints
CASES = {
    "quick jobs in their order": (quick, 50, 60, 120, None, str([x * x for x in range(50)])),
    "a job without end": (busy, 1, 2, 120, None, "['more than 2 s of processor time']"),
    "a thread without end": (in_a_thread, 1, 2, 120, None, "['more than 2 s of processor time']"),
    "tasks that wait for each other": (deadlock, 1, 60, 3, None, "['no progress for 3 s']"),
    "a worker with workers": (workers_of_its_own, 2, 60, 120, None, "[[0, 1, 4], [0, 1, 4]]"),
    "a mistake in a job": (fails, 3, 60, 120, None, ""),
    "the caller gets SIGTERM": (busy, 4, 60, 120, signal.SIGTERM, ""),
    "the caller gets SIGHUP": (busy, 4, 60, 120, signal.SIGHUP, ""),
    "the caller gets SIGINT": (busy, 4, 60, 120, signal.SIGINT, ""),
    "the caller is killed": (busy, 4, 60, 120, signal.SIGKILL, ""),
    "the caller is killed, threads": (in_a_thread, 4, 60, 120, signal.SIGKILL, ""),
    "the caller is killed, workers with workers": (busy_workers_of_its_own, 4, 60, 120, signal.SIGKILL, ""),
    "the caller is killed, a job waits for a program": (other_program, 4, 60, 120, signal.SIGKILL, ""),
}


def child(name):
    job, number, limit, quiet, _, _ = CASES[name]

    def work(x):
        os.write(PIPE, b"+")            # the caller of this program knows now that a worker runs
        return job(x)
    print(list(workers.run(work, range(number), late, limit, quiet)), flush=True)


def case(name):
    global PIPE
    *_, end, want = CASES[name]
    read, write = os.pipe()
    p = subprocess.Popen([sys.executable, __file__, "child", name, str(write)], pass_fds=[write], stdout=subprocess.PIPE,
                         stderr=subprocess.PIPE, stdin=subprocess.DEVNULL, text=True)
    os.close(write)
    started = 0
    if end is not None:
        while started < workers.WORKERS:        # both workers are at work
            started += len(os.read(read, 1))
        p.send_signal(end)
        ended = time.monotonic()
    out = p.communicate()[0].strip()
    if end is None:
        ended = time.monotonic()
    while True:                                 # to the end of the pipe
        if not select.select([read], [], [], 30)[0]:
            return "SOMETHING STAYED BEHIND"
        if not os.read(read, 1 << 16):
            break
    os.close(read)
    if end is None and out != want:
        return f"PRINTS {out} INSTEAD OF {want}"
    return f"ok, nothing left after {time.monotonic() - ended:.1f} s"


if __name__ == "__main__":
    if sys.argv[1:2] == ["child"]:
        PIPE = int(sys.argv[3])
        child(sys.argv[2])
    else:
        bad = 0
        for name in CASES:
            text = case(name)
            bad += not text.startswith("ok")
            print(f"{name:50} {text}", flush=True)
        sys.exit(bad > 0)
