"""Jobs in a few processes that cannot outlive the program that started them.

    for result in workers.run(work, jobs, late): ...

gives work(job) in the order of the jobs. Each job runs in a process of its own, which is the head of its own process
group. The group is ended when the caller is done, fails or gets SIGTERM or SIGHUP; when the caller is killed, the worker
notices it within a second and ends its group itself. A job that needs more than `limit` seconds of processor time, or makes
no progress for `quiet` seconds (tasks that wait for each other), is ended, and its result is late(job, why).
"""
import atexit
import os
import pickle
import resource
import selectors
import signal
import sys
import time

WORKERS = 2
NICE = 15
GROUPS = set()          # workers that run now; each number is a process and its group


def end_groups():
    for pid in list(GROUPS):
        end_group(pid)


def end_group(pid):
    try:
        os.killpg(pid, signal.SIGKILL)
    except ProcessLookupError:
        pass
    except PermissionError:         # macOS: the group has only processes that have ended already
        pass


def leave(number, _):
    raise SystemExit(128 + number)


def run(work, jobs, late, limit=60, quiet=120, count=WORKERS):
    os.nice(max(0, NICE - os.nice(0)))
    before = {s: signal.signal(s, leave) for s in (signal.SIGTERM, signal.SIGHUP)}
    jobs, results, given, begun = list(jobs), {}, 0, 0
    pipes = selectors.DefaultSelector()
    sys.stdout.flush()
    sys.stderr.flush()
    try:
        while given < len(jobs):
            while begun < len(jobs) and len(GROUPS) < count:
                pid, pipe = start(work, jobs[begun], limit, quiet)
                pipes.register(pipe, selectors.EVENT_READ, (begun, pid, []))
                begun += 1
            for key, _ in pipes.select():
                number, pid, parts = key.data
                part = os.read(key.fd, 1 << 16)
                if part:
                    parts.append(part)
                    continue
                pipes.unregister(key.fd)
                os.close(key.fd)
                end_group(pid)      # what the job itself has started
                status = os.waitpid(pid, 0)[1]
                GROUPS.discard(pid)
                results[number] = answer(b"".join(parts), status, jobs[number], late, limit)
            while given in results:
                yield results.pop(given)
                given += 1
    finally:
        for pid in list(GROUPS):
            end_group(pid)
            os.waitpid(pid, 0)
            GROUPS.discard(pid)
        for key in list(pipes.get_map().values()):
            os.close(key.fd)
        pipes.close()
        for s, old in before.items():
            signal.signal(s, old)


def answer(data, status, job, late, limit):
    if not data:
        killed = os.WTERMSIG(status) if os.WIFSIGNALED(status) else 0
        return late(job, f"more than {limit} s of processor time" if killed in (signal.SIGXCPU, signal.SIGKILL)
                    else f"the worker ended with status {status}")
    kind, value = pickle.loads(data)
    if kind == "result":
        return value
    if kind == "late":
        return late(job, value)
    raise RuntimeError(f"{job}: {value}")


def start(work, job, limit, quiet):
    pipe, end = os.pipe()
    parent = os.getpid()
    pid = os.fork()
    if pid:
        os.close(end)
        GROUPS.add(pid)
        try:
            os.setpgid(pid, pid)    # also here: the group has to exist before anybody can end it
        except (PermissionError, ProcessLookupError):
            pass
        return pid, pipe
    code = 1
    try:
        os.setpgid(0, 0)
        GROUPS.clear()
        os.close(pipe)
        for s in (signal.SIGTERM, signal.SIGHUP):
            signal.signal(s, signal.SIG_DFL)
        watch(parent, end, limit, quiet)
        try:
            data = "result", work(job)
        except Exception as e:
            data = "failure", f"{type(e).__name__}: {e}"
        signal.setitimer(signal.ITIMER_REAL, 0)
        send(end, data)
        code = 0
    finally:
        os._exit(code)              # not through the caller's own `finally` and atexit


def send(end, data):
    data = memoryview(pickle.dumps(data))
    while data:
        data = data[os.write(end, data):]


def processor_time(soon, last):
    """The kernel ends this process after so many seconds. Inside of a worker the limit of the worker stays the upper one."""
    hard = resource.getrlimit(resource.RLIMIT_CPU)[1]
    if hard != resource.RLIM_INFINITY:
        soon, last = min(soon, hard), min(last, hard)
    resource.setrlimit(resource.RLIMIT_CPU, (soon, last))


def watch(parent, end, limit, quiet):
    """Inside of a worker: once a second, does somebody still wait, and is there time left?"""
    processor_time(limit + 5, limit + 10)   # when Python itself does not come to look: the kernel ends the process
    grown = [0.0, time.monotonic()]     # processor time, and when it had grown last

    def look(*_):
        used, now = time.process_time(), time.monotonic()
        if used - grown[0] > 0.02:
            grown[:] = used, now
        if os.getppid() != parent:
            os.killpg(0, signal.SIGKILL)
        if used > limit:
            why = f"more than {limit} s of processor time"
        elif now - grown[1] > quiet:
            why = f"no progress for {quiet} s"
        else:
            return
        send(end, ("late", why))
        os.killpg(0, signal.SIGKILL)

    signal.signal(signal.SIGALRM, look)
    signal.setitimer(signal.ITIMER_REAL, 1, 1)


atexit.register(end_groups)
