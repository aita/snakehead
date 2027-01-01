# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""Dicts of dynamic code that threads share, taken by typed code while others write them: no write is lost."""

import threading

import givendicts_typed as t

shared = {}


def writer(d, start, k):
    start.wait()
    for i in range(300):
        d["%d.%d" % (k, i)] = i
        if i % 3 == 0:
            del d["%d.%d" % (k, i)]
        if i == 150:
            t.fill(d, "typed %d" % k)


def main():
    for turn in range(40):
        d = {}
        shared["d"] = d
        start = threading.Event()
        threads = [threading.Thread(target=writer, args=(d, start, k)) for k in range(4)]
        for x in threads:
            x.start()
        start.set()
        for x in threads:
            x.join()
        if len(d) != 805 or t.same(d) is not d or sum(1 for _ in d) != 805:
            print("turn", turn, len(d))
    print("done", len(shared["d"]))


main()
