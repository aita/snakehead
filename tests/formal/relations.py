"""Places where relations between values prove what a check would test, each as tight as it can be: with a claim narrower
by one at either end (snakehead-formal relations --narrower), the verified walk must refuse it
(relations.claims.txt has the ones that hold so too, and why is said here)."""


def last(xs: list[int]) -> int:
    return xs[len(xs) - 1] if xs else 0


def bisect(xs: list[int], x: int) -> int:
    lo, hi = 0, len(xs)
    while lo < hi:
        mid = (lo + hi) // 2
        if xs[mid] < x:
            lo = mid + 1
        else:
            hi = mid
    return lo


def wrapped(xs: list[int], k: int) -> int:
    t = 0
    for _ in range(3):
        if xs:
            t += xs[k % len(xs)]
        k += 1
    return t


def aliased(xs: list[int]) -> int:
    """Two names of one list: the pop() through one is known of the other."""
    ys = xs
    t = 0
    while len(xs) > 0:
        t += ys[0]
        ys.pop()
    return t


def left_early(xs: list[int], x: int) -> int:
    """What holds after a loop holds on each way out of it: after the break alone, i < len(xs)."""
    i = 0
    while i < len(xs):
        if xs[i] == x:
            break
        i += 1
    else:
        return -1
    return xs[i]


def skipping(xs: list[int]) -> int:
    """i is at least 1 where it is used, so that its low end holds narrower by one."""
    t = 0
    i = 0
    while i < len(xs):
        i += 1
        if i % 2 == 0 or i == len(xs):
            continue
        t += xs[i]
    return t


def after_an_error(xs: list[int], i: int) -> int:
    """The index that did not raise says where i is; the handler knows nothing of it."""
    try:
        t = xs[i]
        return t + xs[i]
    except IndexError:
        return -1


def split(total: int, parts: int) -> int:
    if parts <= 0:
        return 0
    return total // parts + total % parts


def shifted(x: int, n: int) -> int:
    return x << n if 0 <= n < 8 else 0


def weight(xs: list[int], i: int) -> int:
    """It changes no length, and so does no function that calls only such ones."""
    return len(xs) - i


def weighed(xs: list[int]) -> int:
    t = 0
    for i in range(len(xs)):
        t += weight(xs, i)
        t *= xs[i]
    return t


class Kept:
    def __init__(self, n: int) -> None:
        self.n = n

    def seen(self, xs: list[int]) -> int:
        return self.n


class Below(Kept):
    def seen(self, xs: list[int]) -> int:
        return weight(xs, 0)


def through_any(k: Kept, xs: list[int]) -> int:
    """The method of the class or of the one below it."""
    if not xs:
        return 0
    t = k.seen(xs) + Kept(1).n
    return t + xs[-1]


def shortens(xs: list[int]) -> int:
    xs.clear()
    return 0


def after_shortens(xs: list[int]) -> int:
    """No claim here: the index keeps its check."""
    if not xs:
        return 0
    t = shortens(xs)
    try:
        return t + xs[0]
    except IndexError:
        return -1


def main() -> None:
    xs = [2, 3, 5, 7]
    print(last(xs), last([]), [bisect(xs, x) for x in range(9)], wrapped(xs, -6), wrapped([], 1))
    print(left_early(xs, 5), left_early(xs, 4), skipping(xs), after_an_error(xs, -4), after_an_error(xs, 4))
    print(split(17, 5), split(1, 0), shifted(3, 2), shifted(3, 0), shifted(3, 9))
    print(weighed(xs), through_any(Kept(3), xs), through_any(Below(3), xs), aliased(xs), xs, after_shortens([1]))


main()
