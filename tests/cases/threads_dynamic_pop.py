# SPDX-License-Identifier: MIT
# snakehead: dynamic
"""A list that threads share in dynamic code: pop(), pop(i), insert(), reverse() and extend() each at one moment, so that
nothing is lost or there twice."""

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


main()
