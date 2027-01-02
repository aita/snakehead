# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""A dict or a set of dynamic code that threads give to typed code at once, as the same type, while others read all of it:
each has the one that the first of them made of it, and no reader sees it empty."""

import threading

import givendicts_typed as t

bad = []


def give(what, d, start, k):
    start.wait()
    try:
        if what == "strs":
            t.fill(d, "k%d" % k)
        elif what == "ints":
            t.put(d, "k%d" % k)
        elif what == "set":
            t.add(d, 1000 + k)
        elif k == 0:
            (t.fill if what == "read strs" else t.put)(d, "0")
        else:
            for _ in range(20):
                n = [len(d.copy()), len(d | {"1": 1}), len({**d}), len(dict(d)), len(set(d)), len(list(d.items()))]
                if min(n) < 50 or max(n) > 51:
                    bad.append("%s: %s" % (what, n))
                if d == {}:
                    bad.append("%s: empty" % what)
    except Exception as e:
        bad.append("%s: %s: %s" % (what, type(e).__name__, e))


def main():
    for what, size in (("strs", 55), ("ints", 54), ("set", 54), ("read strs", 51), ("read ints", 50)):
        for turn in range(60):
            d = set(range(50)) if what == "set" else {str(i): i for i in range(50)}
            start = threading.Event()
            threads = [threading.Thread(target=give, args=(what, d, start, k)) for k in range(4)]
            for x in threads:
                x.start()
            start.set()
            for x in threads:
                x.join()
            if len(d) != size:
                bad.append("%s: length %d" % (what, len(d)))
        print(what, len(bad), sorted(set(bad))[:3])
        bad.clear()


main()
