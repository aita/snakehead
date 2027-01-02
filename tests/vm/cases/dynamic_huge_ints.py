# SPDX-License-Identifier: MIT
# snakehead: mode=python
# Dynamic code with ints past 64 bits as positions, bounds, counts, hashes and pow() operands.



class H:
    def __init__(self, h: int) -> None:
        self.h = h

    def __hash__(self) -> int:
        return self.h


def show(k, xs, n):
    try:
        if k == 0:
            print(xs[n])
        elif k == 1:
            print(xs[n:], xs[:n], xs[1:n], xs[::n])
        elif k == 2:
            xs[n] = 1
        elif k == 3:
            del xs[n]
        elif k == 4:
            print(xs * n)
        elif k == 5:
            print(n in range(5), n in xs)
        elif k == 6:
            print(chr(n))
        elif k == 7:
            print(n in range(1, 10**6, 7))
        elif k == 8:
            for i in list(range(3))[:n]:
                print(i)
        elif k == 9:
            print(hash(H(n)))
        elif k == 10:
            xs.insert(n, 1)
        elif k == 11:
            xs.pop(n)
        elif k == 12:
            print(round(1.5, n))
        elif k == 13:
            print("%c" % n)
    except (IndexError, ValueError, OverflowError, TypeError, MemoryError) as e:
        print(k, type(e).__name__, e)


def main() -> None:
    for n in (2**64 + 3, -2**70, 2**63, 2**63 - 1, -2**63, 2**62, 2**61 - 1, 7, 0, -1, -9):
        print(n)
        for k in range(14):
            if k == 4 and n > 2**20 and n < 2**63: continue
            show(k, [1, 2, 3], n)
            if k in (0, 1):
                show(k, "a漢b", n)
                show(k, (1, 2, 3), n)


main()


def more(b, e, m):
    try:
        print(pow(b, e, m))
    except (ValueError, TypeError) as x:
        print(type(x).__name__, x)


more(3, -1, 7)
more(2, -1, 4)
more(2**70, 3, 2**65 + 1)
more(5, 3, -(2**63))
more(5, 3, 0)
more(-5, 3, 13)
print([] * 10**18, () * 10**15)
r = range(1, 10, 3)
print(-(2**63) in r, 2**63 in r, 4 in r, 5 in r, 10 in r, 7 in range(10, 0, -3), 10 in range(10, 0, -3), 0 in range(10, 0, -3), 1.0 in r)
