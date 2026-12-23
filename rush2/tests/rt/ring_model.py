"""Every order of steps of the ring in runtime/arm64/ring.S with the way of send and recv in std/core/task.rush, for a few tasks.

    python3 -I tests/rt/ring_model.py                   some seconds
    python3 -I tests/rt/ring_model.py 2 1 2 1,1 0,1     places, capacity, takers, values of each sender, 1 = one that is asked to end

One step here is one access to a shared word. The limits beside the counters are left out: they only save looks at a turn. What is checked: every
value arrives once, the ring is never above its capacity, and there is no state in which somebody sleeps without a limit and nobody can go on.
What this does not show: steps that one core does in another order than they are written.
"""
import sys

GIVE, TAKE = 0, 1
# The words: number and bit of COMES, of GOES, the end, the turns, who waits (givers, takers), signals: only whether a task has seen the
# last one matters
# A task: side, place in the code, values to send, number, bit that it took away, is it counted, has it seen the last signal, wakes to give, got, will it be asked to end


def explore(places, most, senders, takers, enders=0, once=False):
    tasks = [(GIVE, 'begin', n, 0, 0, 0, 0, 0, 0, 0) for n in senders]
    tasks += [(TAKE, 'begin', int(once), 0, 0, 0, 0, 0, 0, int(i < enders)) for i in range(takers)]
    total = sum(senders)
    start = ((0, 0, 0, 0, 0, tuple(range(places)), (0, 0), (0, 0), 0 if once else len(senders)), tuple(sorted(tasks)))
    seen, todo, ends = {start}, [start], 0
    while todo:
        state = todo.pop()
        after = [s for i in range(len(tasks)) for s in step(state, i, places, most)]
        if not after:
            words, ts = state
            asleep = [t for t in ts if t[1] != 'done']
            got = sum(t[8] for t in ts)
            if asleep or got != total and enders < takers:
                return len(seen), 'STUCK or lost: %r' % (state,)
            ends += 1
        for s in after:
            comes, goes = s[0][0], s[0][2]
            if not 0 <= comes - goes <= most:
                return len(seen), 'above the capacity: %r' % (s,)
            if len(seen) > 1500000:
                return len(seen), 'too many states'
            if s not in seen:
                seen.add(s)
                todo.append(s)
    return len(seen), None if ends else 'no end'


def rise(t):
    return (t[0], 'begin', t[2], 0, 0, t[5], 0, 0, t[8], t[9])


def step(state, i, places, most):
    words, ts = state
    comes, comes_bit, goes, goes_bit, shut, turns, waits, signals, open_ = words
    side, at, left, n, bit, counted, saw, wakes, got, ends = ts[i]
    out = []

    def go(at, n=n, bit=bit, counted=counted, saw=saw, wakes=wakes, left=left, got=got, ends=ends, woken=None, all_=False, signal=None, **w):
        v = dict(comes=comes, comes_bit=comes_bit, goes=goes, goes_bit=goes_bit, shut=shut, turns=turns, waits=waits, signals=signals, open_=open_)
        v.update(w)
        me = (side, at, left, n, bit, counted, saw, wakes, got, ends)
        if at == 'begin' or at == 'done':
            me = (side, at, left, 0, 0, counted, 0, 0, got, ends)
        new = list(ts)
        new[i] = me
        if signal is not None:
            new = [t[:6] + (0,) + t[7:] if t[0] == signal else t for t in new]
        words = tuple(v.values())
        sleepers = [k for k, t in enumerate(new) if t[1] == 'asleep' and t[0] == woken]
        if not sleepers:
            out.append((words, tuple(sorted(new))))
        elif all_:
            out.append((words, tuple(sorted(rise(t) if k in sleepers else t for k, t in enumerate(new)))))
        else:
            for k in sleepers:
                out.append((words, tuple(sorted(rise(t) if j == k else t for j, t in enumerate(new)))))

    def add(pair, k, d):
        return tuple(x + d if j == k else x for j, x in enumerate(pair))

    if at == 'begin':                   # the signal is read before the ring
        if side == GIVE and left == 0:
            go('last')
        elif left < 0:                  # this taker wanted one value and has it
            go('done')
        else:
            go('counter', saw=1, wakes=0)
    elif at == 'counter':
        if side == GIVE:
            go('look', n=comes, bit=comes_bit)
        else:
            go('look', n=goes, bit=goes_bit)
    elif at == 'look':
        turn = turns[n % places]
        if side == GIVE:
            ready = turn == n and turns[(n - most) % places] >= n - most + places
            late = turn > n
        else:
            ready = turn == n + 1
            late = turn > n + 1
        go('claim' if ready else 'counter' if late else 'end' if side == TAKE else 'mark' if counted else 'count')
    elif at == 'end':
        go(('over' if counted else 'done') if shut and comes == n else 'mark' if counted else 'count')
    elif at == 'over':
        go('done', counted=0, waits=add(waits, side, -1))
    elif at == 'count':
        go('counter', counted=1, waits=add(waits, side, 1))
    elif at == 'mark':
        if side == GIVE:
            go('sleep' if goes <= n - most else 'begin', goes_bit=1)
        else:
            go('begin' if comes > n else 'over' if shut else 'sleep', comes_bit=1)
    elif at == 'sleep':                 # the system compares the signal and lays us to sleep in one step
        go('asleep' if saw else 'begin')
    elif at == 'asleep':
        if ends:
            go('leave')
    elif at == 'leave':                 # rt_ring_leave, then a signal for all of our side
        go('leave signal', counted=0, waits=add(waits, side, -1))
    elif at == 'leave signal':
        go('leave wake', signal=side)
    elif at == 'leave wake':
        go('done', woken=side, all_=True)
    elif at == 'claim':
        if side == GIVE:
            if (comes, comes_bit) != (n, bit):
                go('counter')
            else:
                go('turn', comes=n + 1, comes_bit=0, wakes=bit)
        elif (goes, goes_bit) != (n, bit):
            go('counter')
        else:
            go('turn', goes=n + 1, goes_bit=0, wakes=bit)
    elif at == 'turn':
        new = n + 1 if side == GIVE else n + places
        go('others' if counted else 'signal', turns=tuple(new if k == n % places else t for k, t in enumerate(turns)), left=left - 1 if side == GIVE else -1 if left == 1 else left, got=got + side)
    elif at == 'others':
        go('ask' if waits[side] > 1 else 'signal', counted=0, waits=add(waits, side, -1))
    elif at == 'ask':                   # n = what the other counter was
        if side == GIVE:
            go('compare', n=goes, goes_bit=1)
        else:
            go('signal' if shut else 'compare', n=comes, comes_bit=1, wakes=wakes | (4 if shut else 0))
    elif at == 'compare':
        there = comes - most < n if side == GIVE else n > goes
        go('signal', wakes=wakes | (4 if there else 0))
    elif at == 'signal':
        if wakes & 1:
            go('wake', signal=1 - side)
        elif wakes & 4:
            go('wake', signal=side)
        else:
            go('begin')
    elif at == 'wake':
        go('signal', woken=1 - side if wakes & 1 else side, wakes=wakes & 4 if wakes & 1 else 0)
    elif at == 'last':                  # the last sender closes
        go('close' if open_ == 1 else 'done', open_=open_ - 1)
    elif at == 'close':
        go('close signal', shut=1)
    elif at == 'close signal':
        go('close wake', signal=TAKE)
    elif at == 'close wake':
        go('done', woken=TAKE, all_=True)
    return out


SMALL = [(2, 1, (3,), 1, 0), (2, 2, (4,), 1, 0), (2, 1, (1, 1), 1, 0), (2, 2, (2, 1), 1, 0), (2, 1, (2,), 2, 0), (2, 2, (2,), 2, 0), (2, 1, (1, 1), 2, 0),
         (2, 1, (1,), 2, 1), (2, 2, (2,), 2, 1)]
# Nobody closes, each taker wants one value: then nothing but the wakes of the ring itself can help who sleeps
ONCE = [(2, 1, (2,), 2, 0), (2, 2, (2,), 2, 0), (2, 1, (1, 1), 2, 0)]
if len(sys.argv) > 1:
    a = sys.argv[1:]
    ONCE = []
    SMALL = [(int(a[0]), int(a[1]), tuple(int(x) for x in a[3].split(',')), int(a[2]), int(a[4]) if len(a) > 4 else 0)]
bad = 0
for k, (places, most, senders, takers, enders) in enumerate(SMALL + ONCE):
    states, wrong = explore(places, most, senders, takers, enders, k >= len(SMALL))
    print('places %d capacity %d senders %s takers %d asked to end %d: %d states %s' % (places, most, senders, takers, enders, states, wrong or 'right'), flush=True)
    bad += wrong is not None
sys.exit(bad > 0)
