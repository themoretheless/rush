"""Every order of steps of the lock in runtime/arm64/lock.S, for a few threads.

    python3 -I tests/rt/lock_model.py               about a second
    python3 -I tests/rt/lock_model.py wwrr 3wwr     these threads: w writes, r reads, f writes and fails, s resets;
                                                    3 = each of them three times

One step here is one access to a shared word in the assembly. What is checked: a writer is alone, readers are only
with readers, and there is no state in which somebody sleeps and nobody else can go on.
"""
import sys

WRITER, WRITERS, READERS, FAILED, COUNT = 1 << 31, 1 << 30, 1 << 29, 1 << 28, (1 << 28) - 1
WORDS = 16                              # NOTIFY and PHASE count modulo this, far more than there are changes

# A thread is (kind, place, a, b, rounds): a, b are its registers. The rest of the state: LOCK, NOTIFY, PHASE
DONE, FAST, INSIDE = 'done', 'fast', 'inside'


def held(lock):
    return lock & (WRITER | COUNT)


def steps(threads, i, lock, notify, phase):
    """-> list of (threads, lock, notify, phase) after one step of thread i"""
    kind, place, a, b, rounds = threads[i]
    out = []

    def go(place, a=0, b=0, lock=lock, notify=notify, phase=phase, woken=None):
        ts = list(threads)
        again = place == DONE and rounds > 1
        ts[i] = (kind, FAST if again else place, a, b, rounds - (place == DONE))
        for k in woken or ():
            t = ts[k]
            ts[k] = (t[0], 'w_woken' if t[1] == 'w_asleep' else 'r_woken') + t[2:]
        out.append((tuple(ts), lock, notify, phase))

    def sleepers(name):
        return [k for k, t in enumerate(threads) if t[1] == name]

    reads = kind == 'r'
    if place == FAST:
        if reads:
            if lock & (WRITER | WRITERS | READERS | FAILED) == 0: go(INSIDE, lock=lock + 1)
            else: go('r_loop')
        elif lock == 0: go(INSIDE, lock=WRITER)
        else: go('w_loop')
    # writers: a = WRITERS once it has slept, b = value of NOTIFY
    elif place == 'w_loop':
        if lock & FAILED and kind != 's': go(DONE)
        elif not held(lock): go(INSIDE, lock=lock | WRITER | a)
        elif lock & COUNT and not lock & WRITERS: go('w_loop', a, lock=lock | WRITERS)
        else: go('w_wait', a, lock=lock | WRITERS)      # or it looks once more, which changes nothing
    elif place == 'w_wait': go('w_check', a, notify)
    elif place == 'w_check':
        if not lock & WRITERS or not held(lock): go('w_loop', a)
        else: go('w_sleep', a, b)
    elif place == 'w_sleep': go('w_asleep' if notify == b else 'w_woken', a, b)
    elif place == 'w_woken': go('w_loop', WRITERS)
    # readers: a = 1 once it has slept, b = value of PHASE
    elif place == 'r_loop':
        if lock & FAILED: go(DONE)
        elif not lock & WRITER and (a or not lock & (WRITERS | READERS)): go(INSIDE, lock=lock + 1)
        else: go('r_wait', a, lock=lock | READERS)
    elif place == 'r_wait': go('r_check', a, phase)
    elif place == 'r_check':
        if not lock & READERS: go('r_loop', a)
        else: go('r_sleep', a, b)
    elif place == 'r_sleep': go('r_asleep' if phase == b else 'r_woken', a, b)
    elif place == 'r_woken': go('r_loop', 1)
    # giving back: a = 1: a writer was inside before
    elif place == INSIDE:
        if reads:
            left = lock - 1
            if left & COUNT == 0 and left & (WRITERS | READERS): go('hand', 0, lock=left)
            else: go(DONE, lock=left)
        elif kind == 'f': go('fail_1', lock=FAILED)
        else:
            rest = lock & ~WRITER & ~FAILED             # a reset has taken the mark away before
            if rest: go('hand', 1, lock=rest)
            else: go(DONE, lock=rest)
    elif place == 'hand':
        if held(lock) or not lock & (WRITERS | READERS): go(DONE)
        elif lock & READERS and (a or not lock & WRITERS): go('hand_readers', lock=lock & ~READERS)
        else: go('hand_writer', lock=lock & ~WRITERS | READERS)
    elif place == 'hand_readers': go('wake_readers', phase=(phase + 1) % WORDS)
    elif place == 'wake_readers':
        asleep = sleepers('r_asleep')
        if asleep: go(DONE, woken=asleep)
        else: go('hand', 0)
    elif place == 'hand_writer': go('wake_writer', notify=(notify + 1) % WORDS)
    elif place == 'wake_writer':
        asleep = sleepers('w_asleep')
        for k in asleep: go(DONE, woken=[k])
        if not asleep: go('hand', 1)
    elif place == 'fail_1': go('fail_2', notify=(notify + 1) % WORDS)
    elif place == 'fail_2': go('fail_3', woken=sleepers('w_asleep'))
    elif place == 'fail_3': go('fail_4', phase=(phase + 1) % WORDS)
    elif place == 'fail_4': go(DONE, woken=sleepers('r_asleep'))
    return out


def check(kinds):
    rounds = int(kinds[0]) if kinds[0].isdigit() else 1
    first = (tuple((k, FAST, 0, 0, rounds) for k in kinds if not k.isdigit()), 0, 0, 0)
    before = {first: None}
    work = [first]
    while work:
        state = work.pop()
        threads = state[0]
        inside = [t[0] for t in threads if t[1] == INSIDE]
        wrong = len(inside) > 1 and set(inside) != {'r'}
        nexts = []
        for i in range(len(threads)): nexts += steps(threads, i, *state[1:])
        stuck = not nexts and any(t[1] != DONE for t in threads)
        if not nexts and not stuck and held(state[1]): wrong = True
        if wrong or stuck:
            print('two inside' if wrong else 'nobody can go on')
            way = []
            while state: way.append(state); state = before[state]
            for s in reversed(way): print(' %08x %d %d ' % s[1:], ' '.join('%s:%s(%x,%x)' % t[:4] for t in s[0]))
            return False
        for n in nexts:
            if n not in before: before[n] = state; work.append(n)
    print('%-8s %8d states, all well' % (kinds, len(before)))
    return True


good = True
for kinds in sys.argv[1:] or ['wwr', 'wrr', 'www', 'fwr', 'fsr', 'fsw', '3wr', '3ww']: good = check(kinds) and good
sys.exit(0 if good else 1)
