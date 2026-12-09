"""list.sort(key=f) whose key changes the list, which is empty while the keys are computed: a
ValueError after the sort, the list sorted, as CPython tests its allocated size, so also where
the key adds an element and takes it out again, leaving the list empty. Emptying the
empty list, or reading it, changes nothing.
"""

xs: list[int] = [3, 1, 2]


def add_pop(v: int) -> int:
    xs.append(v)
    xs.pop()
    return v


def add_clear(v: int) -> int:
    xs.insert(0, v)
    xs.clear()
    return v


def add_keep(v: int) -> int:
    if v == 1:
        xs.append(9)
    return -v


def clear_only(v: int) -> int:
    xs.clear()
    return v


def reads(v: int) -> int:
    return v + len(xs) + sum(xs)


def sort_inside(v: int) -> int:
    xs.sort()
    return v


def main() -> None:
    for key in [add_pop, add_clear, add_keep, clear_only, reads, sort_inside]:
        xs[:] = [3, 1, 2]
        try:
            xs.sort(key=key)
            print("sorted", xs)
        except ValueError as e:
            print("ValueError:", e, xs)
    xs[:] = [3, 1, 2]
    xs.sort(key=add_pop, reverse=True)


main()
