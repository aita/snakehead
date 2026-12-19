# SPDX-License-Identifier: MIT
# Lists of each element kind the VM keeps at its own width: bool, int, float and references
# (None among them); with enough allocation for the collector to run in between.


class Box:
    def __init__(self, label: str) -> None:
        self.label = label


def sieve(n: int) -> list[int]:
    flags = [True] * (n + 1)
    flags[0] = False
    flags[1] = False
    for i in range(2, n + 1):
        if flags[i]:
            j = i * i
            while j <= n:
                flags[j] = False
                j += i
    return [i for i in range(n + 1) if flags[i]]


def main() -> None:
    bs = [True, False, True]
    bs.append(False)
    bs[1] = True
    print(bs, len(bs), bs[-1], False in bs)
    print(sorted(bs), bs == [True, True, True, False], bs * 2)

    xs = [5, -3, 8]
    xs.extend([1, 2])
    xs.insert(0, 100)
    print(xs, xs.pop(), xs.pop(0), sum(xs), min(xs), max(xs), sorted(xs), xs[1:3])

    fs = [2.5, -1.0, 3.25]
    fs.append(0.5)
    fs.sort()
    print(fs, sum(fs, 0.0), min(fs), max(fs), [f * 2 for f in fs], 3.25 in fs)

    ss = "b a c".split()
    ss.append("d")
    ss.reverse()
    print(ss, " ".join(ss), sorted(ss), "c" in ss, ss[0:2])

    opts: list[Box | None] = [Box("p"), None]
    opts.append(None)
    first = opts[0]
    print(len(opts), opts[1] is None, first.label if first is not None else "-")

    grid = [[0] * 3 for _ in range(3)]
    grid[1][2] = 7
    print(grid, [row[2] for row in grid])

    counts = {"x": True, "y": False}
    print(list(counts.values()), list(counts.keys()), list(counts.items()))
    nums = {3: 1.5, 1: 2.5}
    print(sorted(nums.keys()), list(nums.values()))

    a, b, c = (10, 20, 30)
    print(a + b + c)

    primes = sieve(2000)
    print(len(primes), primes[:10], primes[-1])

    # allocation: the boxes stay reachable only through a list of references
    boxes = [Box("b" + str(i)) for i in range(200)]
    total = 0
    for r in range(60):
        junk = [str(i) * 5 for i in range(300)]
        total += len(junk)
        floats = [i * 0.5 for i in range(300)]
        total += len(floats)
    print(total, boxes[0].label, boxes[199].label, len([x for x in boxes if x.label.endswith("7")]))


main()
