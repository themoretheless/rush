"""Independent greedy decoder for the checkpoint written by 3b-train.

Use Python floats and the standard library only. Verify the exported matrices
without calling the Rush tensor operators or using the training loss log.
"""

import math
from operator import mul


DIM, HEAD, CTX = 96, 24, 64


def dot(a, b):
    return sum(map(mul, a, b))


def project(x, columns):
    return [dot(x, column) for column in columns]


def residual(x, y):
    return [a + b for a, b in zip(x, y)]


def normalize(x):
    scale = math.sqrt(dot(x, x) / len(x) + 1e-6)
    return [v / scale for v in x]


def rotate(x, position):
    half = HEAD // 2
    for i in range(half):
        angle = position * 10000 ** (-i / half)
        c, s = math.cos(angle), math.sin(angle)
        for j in range(i, DIM, HEAD):
            a, b = x[j], x[j + half]
            x[j], x[j + half] = c * a - s * b, s * a + c * b
    return x


def attention(q, history):
    out = []
    for start in range(0, DIM, HEAD):
        head = slice(start, start + HEAD)
        scores = [dot(q[head], k[head]) / math.sqrt(HEAD) for k, _ in history]
        top = max(scores)
        weights = [math.exp(s - top) for s in scores]
        denom = sum(weights)
        for column in zip(*(v[head] for _, v in history)):
            out.append(dot(weights, column) / denom)
    return out


def decode(table, columns, alphabet, text):
    histories = [[], []]
    # Feed back only the decoder’s own predictions after the two-letter prefix.
    output = text[:2]
    losses = []
    for pos in range(CTX):
        x = table[alphabet.index(output[pos])]
        for layer, history in enumerate(histories):
            name = f"blocks.{layer}."
            n = normalize(x)
            q = rotate(project(n, columns[name + "q"]), pos)
            k = rotate(project(n, columns[name + "k"]), pos)
            history.append((k, project(n, columns[name + "v"])))
            x = residual(x, attention(q, history))
            u = project(normalize(x), columns[name + "up"])
            x = residual(x, project([v / (1 + math.exp(-v)) for v in u], columns[name + "down"]))
        logits = project(normalize(x), columns["out"])
        if pos > 0:
            best = max(logits)
            output += alphabet[logits.index(best)]
            # After the exact match below, the best token is the true target.
            losses.append(math.log(sum(math.exp(v - best) for v in logits)))
    assert output == text[:CTX + 1], (output, text[:CTX + 1])
    loss = sum(losses) / len(losses)
    assert math.isfinite(loss) and loss < 0.02, loss
    return len(losses), loss


def verify(weights, text):
    alphabet = sorted(set(text))
    columns = {name: list(zip(*matrix)) for name, matrix in weights.items() if name != "table"}
    # The same initial character can lead to different continuations.
    count, worst = 0, 0.0
    for prefix in ("ru", "rs", " a", " l"):
        n, loss = decode(weights["table"], columns, alphabet, text[text.index(prefix):])
        assert n == CTX - 1
        count += n
        worst = max(worst, loss)
    return count, worst
