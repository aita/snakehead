# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""list.sort() without a key while other threads change the list: one step for them where no comparison runs code of the
program's, so no change is lost, nobody sees the list empty, and there is no ValueError."""
import threading

bad = []


def sorter(d, start, reverse):
    start.wait()
    for _ in range(60):
        try:
            d.sort(reverse=reverse)
        except Exception as e:
            bad.append("%s: %s" % (type(e).__name__, e))


def adder(d, start, k, make, done):
    start.wait()
    for i in range(400):
        d.append(make(1000 * k + i * 7 % 400))
        done.append(1)
        if i % 50 == 0:
            d.insert(0, make(-i))
            done.append(1)
            d.pop()
            done.pop()
        if len(d) == 0:
            bad.append("empty")


KINDS = {
    "int": lambda i: i,
    "str": lambda i: "s%d" % i,
    "float": lambda i: i / 4,
    "mixed": lambda i: i if i % 2 else i / 4,
    "tuple": lambda i: (i % 7, "s%d" % i),
}


def main():
    for name, make in KINDS.items():
        for turn in range(30):
            d = [make(5), make(3)]
            done = [1, 1]
            start = threading.Event()
            threads = [threading.Thread(target=sorter, args=(d, start, turn % 2 == 1))]
            threads += [threading.Thread(target=adder, args=(d, start, k, make, done)) for k in range(1, 4)]
            for x in threads:
                x.start()
            start.set()
            for x in threads:
                x.join()
            if len(d) != len(done):
                bad.append("length %d of %d" % (len(d), len(done)))
            d.sort()
            if any(b < a for a, b in zip(d, d[1:])):
                bad.append("order")
        print(name, len(bad), sorted(set(bad))[:3])
        bad.clear()


main()
