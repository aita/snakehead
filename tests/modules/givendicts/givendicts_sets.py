# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""A set of dynamic code that one thread gives to typed code while others change it or read all of it: no change is lost,
and no reader sees it empty."""

import threading

import givendicts_typed as t

bad = []


def write(d, start, k):
    start.wait()
    try:
        for i in range(150):
            x = 1000 * (k + 1) + i
            d.add(x)
            if i % 3 == 0:
                d.remove(x)
            elif i % 3 == 1:
                d.update([x + 500])
                d ^= {x + 500}
                d -= {x + 500}
            if i == 20 + k:
                t.add(d, k)
    except Exception as e:
        bad.append("write: %s: %s" % (type(e).__name__, e))


def read(d, start, k):
    start.wait()
    try:
        whole = set(range(50))
        for i in range(60):
            if k == 0:
                if i == 10:
                    t.add(d, 3)
                continue
            n = [len(d), len(d.copy()), len(list(d)), len(d | {1}), len(sorted(d)), sum(1 for q in range(50) if q in d), len(set(d)), len(d & whole), len([q for q in d]), len({1} | d)]
            if n != [50] * 10:
                bad.append("read: %s" % n)
            if d != whole or not d >= {4} or not d.issubset(whole) or d.isdisjoint({7}) or d - whole or d ^ whole:
                bad.append("read: compared")
    except Exception as e:
        bad.append("read: %s: %s" % (type(e).__name__, e))


def work(what, d, start, k):
    (write if what == "write" else read)(d, start, k)


def main():
    for what, first, size in (("write", 0, 404), ("read", 50, 50)):
        for turn in range(60):
            d = set(range(first))
            start = threading.Event()
            threads = [threading.Thread(target=work, args=(what, d, start, k)) for k in range(4)]
            for x in threads:
                x.start()
            start.set()
            for x in threads:
                x.join()
            if len(d) != size:
                bad.append("length %d" % len(d))
        print(what, len(bad), sorted(set(bad))[:3])
        bad.clear()


main()
