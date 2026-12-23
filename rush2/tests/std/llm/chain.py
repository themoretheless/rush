#!/usr/bin/env python3
"""The whole chain of tests/std/llm/chain.rush: training, GGUF with eight bits, loading, the same numbers as in training, answers under a grammar."""
import os

from common import HERE, ONMODEL, Bad, main, rush


def chain():
    steps = 3 if ONMODEL else 6                          # more when a round of a loop gives its memory back (tests/bugs/copies_for_each_row.rush)
    text = open(os.path.join(HERE, "chain.rush"), encoding="utf-8").read().replace("STEPS", str(steps))
    first, last, away, right = map(float, rush(text, "chain"))
    if away > 0.05 or not last < first or (not ONMODEL and last > 3.5):
        raise Bad("loss %g to %g, the file is %g away from the training, %d of 25 answers right" % (first, last, away, right))
    return "loss %.2f to %.2f in %d steps, the file within %.1e of the training, %d of 25 additions right" % (first, last, steps, away, right)


if __name__ == "__main__":
    main({"chain": chain})
