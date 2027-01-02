# snakehead: mode=python
"""Lists, sets and dicts of code without hints that threads share: an operation on a whole list is one step for the
others, a dict is read as it is at one moment."""
from threading import Event, Thread

def add(start, ba, xs):
    start.wait()
    for i in range(2000):
        ba.append(i % 256)
        xs.append(i)

def repeat(start, ba, xs):
    start.wait()
    for _ in range(300):
        ba *= 1
        xs *= 1

def main():
    ba = bytearray()
    xs = []
    start = Event()
    ts = [Thread(target=add, args=(start, ba, xs)) for _ in range(2)]
    ts += [Thread(target=repeat, args=(start, ba, xs)) for _ in range(2)]
    for t in ts:
        t.start()
    start.set()
    for t in ts:
        t.join()
    print(len(ba), sum([b for b in ba]), len(xs), sum(xs))


ONES = []
TABLE = {}


def change(done):
    more = [1] * 64
    for k in range(1500):
        ONES.extend(more)
        for i in range(64):
            TABLE[i + k] = 1
        if k % 5 == 4:
            ONES.reverse()
            ONES.clear()
            TABLE.clear()
    done.set()


def look(done, torn):
    while not done.is_set():
        sizes = [len(list(ONES)), len(ONES[:]), len(ONES + []), len(ONES * 1), sum(ONES), ONES.count(1), len([*ONES]), len(sorted(ONES))]
        if any([n % 64 for n in sizes]):
            torn.append(sizes)
        for read in [list, dict, sorted, repr, set, lambda d: d.copy(), lambda d: d | {}, lambda d: list(d.items())]:
            read(TABLE)


def whole():
    done = Event()
    torn = []
    ts = [Thread(target=look, args=(done, torn)) for _ in range(2)] + [Thread(target=change, args=(done,))]
    for t in ts:
        t.start()
    for t in ts:
        t.join()
    print(torn)


main()
whole()
