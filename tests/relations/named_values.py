"""Assignment expressions: what is known of the name, and of a list two names have
(docs/design/relations.md, section 3)."""


def drained(xs: list[int]) -> int:
    t = 0
    while (n := len(xs)) > 0:
        t += xs[n - 1]  # proven
        xs.pop()
    return t


def tested(xs: list[int], i: int) -> int:
    if (j := i + 1) > 0 and j < len(xs):
        return xs[j] + xs[j - 1]  # proven
    return -1


def reassigned(xs: list[int], i: int, k: int) -> int:
    if 0 <= i < len(xs):
        if (i := k) > 3:
            return -1
        try:
            return xs[i]  # kept: another i
        except IndexError:
            return -2
    return -3


def in_a_loop(xs: list[int], k: int) -> int:
    i = 0
    t = 0
    while i < len(xs):
        t += xs[i]  # kept at its start: the test below may leave i below 0
        if (i := i + k) > 5:
            break
        if k == 0:
            break
    return t


def two_names(xs: list[int]) -> int:
    ys = (zs := [1, 2, 3])
    other = ys
    if len(zs) == 3:
        other.clear()
        try:
            return zs[2]  # kept: other is zs
        except IndexError:
            return -1
    return 0


def shrink(xs: list[int]) -> int:
    xs.clear()
    return 0


def given_away(k: int) -> int:
    n = shrink(ys := [1, 2, 3])
    try:
        return ys[2] + n  # kept: the call had the list
    except IndexError:
        return -1


def maybe_not(xs: list[int], c: bool) -> int:
    i = 7
    if c and (i := 0) == 0:
        pass
    try:
        return xs[i]  # kept: i is 7 where c is false
    except IndexError:
        return -1


def main() -> None:
    print(drained([1, 2, 3]), tested([1, 2, 3], 0), reassigned([1], 0, 2), in_a_loop([1, 2, 3], 2))
    print(two_names([]), given_away(0), maybe_not([1], True), maybe_not([1], False))
    try:
        print(in_a_loop([5, 6], -3))
    except IndexError:
        print("IndexError")


if __name__ == "__main__":
    main()
