# SPDX-License-Identifier: MIT
# snakehead: mode=python
# Loops over an object's __iter__ and over range() of its __index__; ranges as keys and sliced.
class I:
    def __iter__(self):
        return iter([1, 2])

    def __index__(self):
        return 3


def main():
    k = I()
    print({range(3): 1}[range(0, 3)], hash(range(0)) == hash(range(5, 2)))
    for x in k:
        print(x)
    print([y for y in k], list(k), sorted(k), max(k))
    print(list(range(k)))
    for i in range(k):
        print(i)
    for i in range(1, k):
        print(i)
    for w in (2**62, 2**31):
        try:
            print(len("%.*f" % (w, 1.5)))
        except (OverflowError, ValueError) as e:
            print(type(e).__name__, e)
    print(range(10)[2:8:3], range(2**63 - 5, 2**63 - 1)[1:], range(-(2**63), 2**63 - 1)[::2**62])


main()
