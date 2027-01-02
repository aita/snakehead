# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""difflib.SequenceMatcher over strs and lists of few letters, with junk, popular elements and nans, and what it keeps of b."""

import difflib
import random

r = random.Random(5)
total = 0


def text(n, letters="abcd"):
    return "".join(letters[r.randrange(len(letters))] for _ in range(n))


def look(s):
    lo = r.randrange(len(s.a) + 1)
    blo = r.randrange(len(s.b) + 1)
    m = s.find_longest_match(lo, None, blo, None)
    return (
        tuple(m),
        [tuple(x) for x in s.get_matching_blocks()],
        s.get_opcodes(),
        round(s.ratio(), 6),
        round(s.quick_ratio(), 6),
        round(s.real_quick_ratio(), 6),
    )


def note(value):
    global total
    for c in repr(value):
        total = (total * 131 + ord(c)) % 1000000007


for i in range(400):
    a, b = text(r.randrange(20)), text(r.randrange(20))
    note(look(difflib.SequenceMatcher(None, a, b)))
    note(look(difflib.SequenceMatcher(lambda c: c == "a", a, b)))
    note(look(difflib.SequenceMatcher(None, list(a), b)))
    note(look(difflib.SequenceMatcher(None, a, list(b))))
    note(look(difflib.SequenceMatcher(None, [ord(c) for c in a], [ord(c) for c in b])))
    if i % 100 == 0:
        print(i, total)
for auto in (True, False):
    s = difflib.SequenceMatcher(
        None,
        text(300, "abcdefghijklmnopqrstuvwxyz"),
        text(260, "abcdefghijklmnopqrstuvwxyzé"),
        auto,
    )
    print(sorted(s.bpopular), len(s.b2j), look(s)[3:])
    s.set_seq1(text(40))
    print(look(s)[3:])
nan = float("nan")
s = difflib.SequenceMatcher(None, [1.0, nan, 2.0], [nan, 1.0, nan, 2.0])
print([tuple(m) for m in s.get_matching_blocks()], s.ratio())
s = difflib.SequenceMatcher(lambda x: x == " ", " abcd", "abcd abcd")
print(s.b2j, s.bjunk, s.bpopular, tuple(s.find_longest_match(0, 5, 0, 9)))
print(difflib.get_close_matches("appel", ["ape", "apple", "peach", "puppy", "appeal"]))
print(
    sum(
        1
        for _ in difflib.unified_diff(
            [text(3) for _ in range(300)], [text(3) for _ in range(300)]
        )
    )
)
