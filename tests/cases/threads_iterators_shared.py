# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""Built-in iterators of values of one type that several threads step: each gets elements of theirs, and nothing worse."""

from threading import Thread

WORDS = [str(i) for i in range(2000)]
TABLE = {w: i for i, w in enumerate(WORDS)}
FORWARD = iter(WORDS)
BACK = reversed(WORDS)


class Held:
    def __init__(self, words):
        self.words = iter(words)
        self.pairs = zip(words, words)
        self.numbered = enumerate(words, 1 << 70)
        self.lengths = map(len, words)
        self.long = filter(lambda w: len(w) > 2, words)

    def step(self, bad):
        for w in self.words:
            if w not in TABLE:
                bad.append(w)
        for a, b in self.pairs:
            if a not in TABLE or b not in TABLE:
                bad.append(a)
        for i, w in self.numbered:
            if i < 1 << 70 or w not in TABLE:
                bad.append(w)
        for n in self.lengths:
            if not 1 <= n <= 4:
                bad.append(str(n))
        for w in self.long:
            if len(w) <= 2:
                bad.append(w)


def walk(bad):
    for w in FORWARD:
        if w not in TABLE:
            bad.append(w)
    for w in BACK:
        if w not in TABLE:
            bad.append(w)


def main():
    held = Held(WORDS)
    last = reversed(TABLE)
    bad = []

    def rest():
        for w in last:
            if w not in TABLE:
                bad.append(w)

    ts = [Thread(target=held.step, args=(bad,)) for _ in range(3)]
    ts += [Thread(target=walk, args=(bad,)) for _ in range(2)]
    ts += [Thread(target=rest) for _ in range(2)]
    for t in ts:
        t.start()
    for t in ts:
        t.join()
    print(bad, list(FORWARD), list(held.words), list(last))


main()
