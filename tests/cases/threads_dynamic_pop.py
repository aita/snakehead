# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""A list that threads share in dynamic code: pop(), pop(i), insert(), reverse(), extend() and remove() each at one moment, so
that nothing is lost or there twice."""

from threading import Thread

ALL = [i if i % 2 else str(i) for i in range(600)]   # (of two types: so a list of values of no one type)
ITEMS = list(ALL)


def taken_at(n):
    mine = []
    for i in range(n):
        mine.append(ITEMS.pop((i * 37) % 100))
        while mine:
            ITEMS.insert((i * 13) % 90, mine.pop())


def taken_last(n):
    for i in range(n):
        x = ITEMS.pop()
        ITEMS.insert((i * 13) % 90, x)


def turned(n):
    for i in range(n):
        x = ITEMS.pop(i % 50)
        ITEMS.reverse()
        ITEMS.insert(i % 40, x)


def held(n):
    for i in range(n):
        mine = [ITEMS.pop(5), ITEMS.pop()]
        ITEMS.extend(mine)


class Same:
    def __init__(self, n):
        self.n = n

    def __eq__(self, other):
        return isinstance(other, Same) and self.n == other.n


EQUAL = [Same(1) if i % 50 else "other" for i in range(1000)]


def removed(n):
    for _ in range(n):
        EQUAL.remove(Same(1))


def work(k):
    if k == 0:
        taken_at(5000)
    elif k == 1:
        taken_last(5000)
    elif k == 2:
        turned(5000)
    else:
        held(5000)


def main():
    for k in range(5):
        threads = [Thread(target=work, args=(k if k < 4 else i,)) for i in range(4)]
        for t in threads:
            t.start()
        for t in threads:
            t.join()
        print(k, len(ITEMS), sorted(ITEMS, key=lambda x: int(x)) == ALL)
    threads = [Thread(target=removed, args=(245,)) for _ in range(4)]
    for t in threads:
        t.start()
    for t in threads:
        t.join()
    print(len(EQUAL), [x for x in EQUAL if x != "other"])


main()
