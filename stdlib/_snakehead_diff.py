# SPDX-License-Identifier: MIT AND PSF-2.0
"""difflib's search for the longest matching block, over numbers in the place of the elements.

Adapted from CPython 3.14's Lib/difflib.py (SequenceMatcher.find_longest_match).
Copyright (c) 2001 Python Software Foundation; All Rights Reserved. Used under the PSF License
Agreement, with the rest of CPython's LICENSE (stdlib/LICENSE-CPYTHON in this repository).
Changes: with types; an element is a number, the places of each in b are a chain, and the lengths are in two lists.
"""

__all__ = ["Places", "text_places"]


class Places:
    """The sequence b, as numbers from 0 on: which of them are junk, and which are looked for (not junk, not popular)"""

    def __init__(self, b: list[int], junk: list[bool], sought: list[bool]) -> None:
        self.b = b
        self.sought = sought
        self.names: list[str] = []   # of a str's characters, by their numbers
        self._numbers: dict[str, int] = {}
        self._junk = junk
        self._count: list[int] = []
        self._a: list[int] = []
        # the first place in b of each element, and the next place of the element at each
        self._first = [-1] * len(junk)
        self._next = [-1] * len(b)
        for j in range(len(b) - 1, -1, -1):
            x = b[j]
            self._next[j] = self._first[x]
            self._first[x] = j
        # the length of the match that ends at a's element and b's place, one further on: of the element before, and now
        self._was = [0] * (len(b) + 1)
        self._now = [0] * (len(b) + 1)

    def set_a(self, a: list[int]) -> None:
        """The other sequence: -1 for an element that b has not"""
        self._a = a

    def set_text(self, a: str) -> None:
        """set_a() of a str, where b is one (text_places)"""
        numbers = self._numbers
        self._a = [numbers.get(c, -1) for c in a]

    def in_both(self) -> int:
        """How many elements a and b have in common, whatever their order"""
        if not self._count:
            self._count = [0] * len(self._junk)
            for x in self.b:
                self._count[x] += 1
        left = self._count[:]
        matches = 0
        for x in self._a:
            if x >= 0:
                if left[x] > 0:
                    matches += 1
                left[x] -= 1
        return matches

    def matched(self) -> int:
        """How many elements the matching blocks have (ratio)"""
        return sum([k for _, _, k in self.blocks()])

    def blocks(self) -> list[tuple[int, int, int]]:
        """The matching blocks in order, adjacent ones as one, without the last of none (get_matching_blocks)"""
        found: list[tuple[int, int, int]] = []
        queue = [(0, len(self._a), 0, len(self.b))]
        while queue:
            alo, ahi, blo, bhi = queue.pop()
            i, j, k = self.longest(alo, ahi, blo, bhi)
            if k:
                found.append((i, j, k))
                if alo < i and blo < j:
                    queue.append((alo, i, blo, j))
                if i + k < ahi and j + k < bhi:
                    queue.append((i + k, ahi, j + k, bhi))
        found.sort()
        i1 = j1 = k1 = 0
        out: list[tuple[int, int, int]] = []
        for i2, j2, k2 in found:
            if i1 + k1 == i2 and j1 + k1 == j2:
                k1 += k2
            else:
                if k1:
                    out.append((i1, j1, k1))
                i1, j1, k1 = i2, j2, k2
        if k1:
            out.append((i1, j1, k1))
        return out

    def longest(self, alo: int, ahi: int, blo: int, bhi: int) -> tuple[int, int, int]:
        """find_longest_match()"""
        a, b, junk, sought, following = self._a, self.b, self._junk, self.sought, self._next
        was, now = self._was, self._now
        besti, bestj, bestsize = alo, blo, 0
        before = -1   # the first place written in `was`
        for i in range(alo, ahi):
            x = a[i]
            started = -1
            if x >= 0 and sought[x]:
                j = self._first[x]
                while j >= 0 and j < blo:
                    j = following[j]
                started = j if j < bhi else -1
                while j >= 0 and j < bhi:
                    k = was[j] + 1
                    now[j + 1] = k
                    if k > bestsize:
                        besti, bestj, bestsize = i - k + 1, j - k + 1, k
                    j = following[j]
            while before >= 0 and before < bhi:
                was[before + 1] = 0
                before = following[before]
            before = started
            was, now = now, was
        while before >= 0 and before < bhi:
            was[before + 1] = 0
            before = following[before]

        # Extend the best by non-junk elements on each end, then by the matching junk on each side (the comments
        # in CPython's find_longest_match() say why)
        for of_junk in (False, True):
            while besti > alo and bestj > blo and junk[b[bestj - 1]] == of_junk and a[besti - 1] == b[bestj - 1]:
                besti, bestj, bestsize = besti - 1, bestj - 1, bestsize + 1
            while (besti + bestsize < ahi and bestj + bestsize < bhi and junk[b[bestj + bestsize]] == of_junk
                   and a[besti + bestsize] == b[bestj + bestsize]):
                bestsize += 1
        return besti, bestj, bestsize


def text_places(b: str, autojunk: bool) -> Places:
    """Places of a str's characters, none of them junk; those that are popular are not looked for"""
    numbers: dict[str, int] = {}
    names: list[str] = []
    places: list[int] = []
    count: list[int] = []
    for c in b:
        x = numbers.get(c, -1)
        if x < 0:
            x = len(names)
            numbers[c] = x
            names.append(c)
            count.append(0)
        places.append(x)
        count[x] += 1
    n = len(b)
    sought = [True] * len(names)
    if autojunk and n >= 200:
        ntest = n // 100 + 1
        sought = [k <= ntest for k in count]
    made = Places(places, [False] * len(names), sought)
    made.names = names
    made._numbers = numbers
    made._count = count
    return made
