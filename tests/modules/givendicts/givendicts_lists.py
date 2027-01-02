# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""A list of dynamic code that one thread gives to typed code, which changes it, keeps it or reads it, while others append to it:
each append() that came back is in the list, no operation fails, and a walk over the list ends at its end."""

import json
import threading

import givendicts_typed as t

ADDS = 400
bad = []


def add(what, d, start, k, done):
    start.wait()
    try:
        for i in range(ADDS):
            x = 1000 * k + i
            d.append("s%d" % x if what == "sorts" else x)
            done.append(1)
    except Exception as e:
        bad.append("append: %s: %s" % (type(e).__name__, e))


def give(what, d, start, done, kept):
    start.wait()
    try:
        for i in range(40):
            if what == "changes" or what == "walks":
                t.first_up(d)
                done.append(1)
            elif what == "sorts":
                t.ordered(d)
            elif what == "keeps":
                if i == 10:
                    kept.append(t.Keeps(d))
                elif i > 10:
                    kept[0].put(-i)
                    done.append(1)
            elif t.summed(d) < 0:
                bad.append("read: a sum below 0")
    except Exception as e:
        bad.append("give: %s: %s" % (type(e).__name__, e))


def walk(d, start):
    start.wait()
    try:
        for _ in range(40):
            before, n = len(d), 0
            for x in d:
                n += 1
            if n < before:
                bad.append("walk: %d of %d" % (n, before))
            if d[0] < 5 or len(d[:]) < before:
                bad.append("walk: a part is gone")
    except Exception as e:
        bad.append("walk: %s: %s" % (type(e).__name__, e))


def main():
    for what in ("changes", "sorts", "keeps", "reads", "walks"):
        for turn in range(40):
            d = json.loads('["a", "b"]' if what == "sorts" else "[5, 6]")
            done, kept = [1, 1], []
            start = threading.Event()
            threads = [threading.Thread(target=add, args=(what, d, start, k, done)) for k in range(1, 4)]
            threads.append(threading.Thread(target=give, args=(what, d, start, done, kept)))
            if what == "walks":
                threads.append(threading.Thread(target=walk, args=(d, start)))
            for x in threads:
                x.start()
            start.set()
            for x in threads:
                x.join()
            if len(d) != len(done):
                bad.append("length %d of %d" % (len(d), len(done)))
            if kept and kept[0].size() != len(d):
                bad.append("the kept one: %d of %d" % (kept[0].size(), len(d)))
            if what == "changes" and d[0] != 45:
                bad.append("first %d" % d[0])
            for k in range(1, 4):   # each thread's own, all of them
                if what == "sorts":
                    mine = sum(1 for x in d if x.startswith("s") and int(x[1:]) // 1000 == k)
                else:
                    mine = [x for x in d if x // 1000 == k and x >= 1000]
                    if mine != sorted(mine):
                        bad.append("order")
                    mine = len(mine)
                if mine != ADDS:
                    bad.append("thread %d: %d" % (k, mine))
        print(what, len(bad), sorted(set(bad))[:4])
        bad.clear()


main()
