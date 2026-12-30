# SPDX-License-Identifier: MIT
"""set() and frozenset() of lists of ints and strs, whose order is CPython's, with equal and colliding ones."""


def seen(xs: list[int]) -> str:
    s = set(xs)
    f = frozenset(xs)
    s2 = set(xs)
    s2.add(1000)
    s2.discard(xs[0] if xs else 0)
    return f"{s} {f} {len(s)} {s2}"


for n in range(14):
    print(seen([i * 8 for i in range(n)]))
    print(seen([(i * i * 31 - 40) % 23 for i in range(n)]))
    print(seen([5 - i for i in range(n)] * 2))
print(seen([-1, -2, -1, 2**61 - 1, 0, 2**70, 2**70, 32, 64]))
words = ["a", "b", "", "a", "ab", "ba", "b", "c", "d", "e"]
for n in range(len(words) + 1):
    s = set(words[:n])
    print(
        len(s),
        sorted(s),
        sorted(frozenset(words[:n])),
        "ab" in s,
        s == set(sorted(words[:n])),
    )
print(sorted(set([1.5, 2.5, 1.5])), len(set([True, False, True])))
big = set([i * 7919 % 100003 for i in range(5000)])
print(len(big), sum(sorted(big)), len(str(big)), str(big)[:60])
