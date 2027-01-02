# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""A set and a dict that typed code holds, read whole by some threads while others add and remove other elements, which makes
their tables anew: each reader sees every element that stays."""
import threading

import givendicts_typed as t

bad = []
BASE = [i * 100003 + 77 for i in range(50)]


def add(what, d, start, k):
    start.wait()
    for i in range(1500):
        x = 10**8 * k + i * 7919
        if what == "set":
            d.add(x)
            d.discard(x)
        else:
            d[str(x)] = i
            del d[str(x)]


def read(what, d, start):
    start.wait()
    try:
        for _ in range(60):
            if what == "set":
                for name, s in (("copy", d.copy()), ("list", list(d)), ("or", d | {1}), ("set", set(d)), ("sorted", sorted(d)), ("and", d & set(BASE))):
                    n = [x for x in s if 1 < x < 10**8]
                    if sorted(n) != BASE:
                        bad.append("%s %d" % (name, len(n)))
                if not d.issuperset(BASE) or not set(BASE) <= d:
                    bad.append("compared")
            else:
                for name, s in (("copy", d.copy()), ("list", list(d)), ("or", d | {"1": 1}), ("dict", dict(d)), ("items", [k for k, v in list(d.items())]), ("spread", {**d})):
                    n = [x for x in s if 1 < len(x) < 9]
                    if n != [str(x) for x in BASE]:
                        bad.append("%s %d" % (name, len(n)))
    except Exception as e:
        bad.append("%s: %s" % (type(e).__name__, e))


def main():
    for what in ("set", "dict"):
        for turn in range(30):
            d = set(BASE) if what == "set" else {str(i): i for i in BASE}
            if what == "set":
                t.add(d, BASE[0])
            else:
                t.put(d, str(BASE[0]))
            start = threading.Event()
            threads = [threading.Thread(target=add, args=(what, d, start, k)) for k in range(1, 3)]
            threads += [threading.Thread(target=read, args=(what, d, start)) for k in range(2)]
            for x in threads:
                x.start()
            start.set()
            for x in threads:
                x.join()
        print(what, len(bad), sorted(set(bad))[:9])
        bad.clear()


main()
