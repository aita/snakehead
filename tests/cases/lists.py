"""Lists beyond append: pop, insert, extend, remove, index, count, clear, reverse, sort
(stable, reverse=True), copy; slices; + and *; del xs[i]; sorted, min, max, sum; lists of
bools. The last line pops from an empty list (IndexError)."""
import sys


def main() -> None:
    xs = [5, 3, 8, 1]
    xs.append(9)
    print(xs.pop(), xs.pop(0), xs)
    xs.insert(1, 7)
    xs.insert(-100, 0)
    xs.insert(100, 4)
    print(xs, xs.index(8), xs.count(3))
    xs.extend([2, 2])
    xs.extend(xs)
    xs.remove(2)
    print(xs, len(xs))
    ys = xs.copy()
    ys.sort()
    print(ys, xs[1:4], xs[:2], xs[-3:], xs[2:], xs[5:1], xs[:])
    ys.reverse()
    print(ys, sorted(xs), sorted(xs, reverse=True))
    del ys[0]
    del ys[-1]
    print(ys)
    words = ["pear", "fig", "apple", "fig"]
    words.sort()
    print(words, min(words), max(words), words.index("fig"))
    fs = [2.5, -1.0, 0.0, -0.0, 3.25]
    fs.sort(reverse=True)
    print(fs, min(fs), max(fs), min(3, 1, 2), max(1.5, 2.5), min("b", "a"))
    print(sum([1, 2, 3]), sum(xs), [1, 2] + [3], [0] * 3, 2 * ["ab"], [1] * -1)
    flags = [True, False, True]
    flags[1] = True
    flags.append(False)
    print(flags, flags[0], flags.count(True), True in flags)
    grow = [1, 2]
    alias = grow
    grow += [3]
    grow += grow
    alias *= 2
    print(grow, alias, len(alias))
    zs: list[int] = []
    zs.clear()
    if len(sys.argv) > 0:
        print(zs.pop())


if __name__ == "__main__":
    main()
