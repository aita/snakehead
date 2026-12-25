"""Places in a list from both ends, on their edges and far outside, read, written and of a tuple in a list; and an if
of several operands, some with a test of their own before them."""


def at(xs: list[int], i: int) -> str:
    try:
        return str(xs[i])
    except IndexError as e:
        return str(e)


def put(xs: list[int], i: int) -> str:
    try:
        xs[i] = i
        return str(xs)
    except IndexError as e:
        return str(e)


def part(xs: list[tuple[int, str]], i: int) -> str:
    try:
        return xs[i][1]
    except IndexError as e:
        return str(e)


def near(xs: list[int], i: int, d: dict[int, int]) -> int:
    n = 0
    if i > 0 and xs[i - 1] == 0:
        n += 1
    if i < len(xs) - 1 and xs[i + 1] == 0 and i in d and d[i] > 1:
        n += 10
    if xs[i] == 0 and i >= 0 and xs[-i] == 0:
        n += 100
    if i > 1 and (m := xs[i - 2]) > 0 and m < 9:
        n += m * 1000
    return n


def main() -> None:
    far = 2**63 - 1
    lists: list[list[int]] = [[], [5], [5, 6, 7]]
    for xs in lists:
        for i in (0, 1, 2, 3, -1, -2, -3, -4, far, -far, -far - 1, far + 1, 10**30, -(10**30)):
            print(i, at(xs, i), put(list(xs), i), part([(x, f"<{x}>") for x in xs], i))
        for k in range(-4, 5):
            print(k, at(xs, k), end=" ")
        print()
    ys = [0, 1, 0, 0, 3, 0]
    print([near(ys, i, {2: 2, 4: 1, 1: 7}) for i in range(len(ys))])
    try:
        near(ys, 6, {})
    except IndexError as e:
        print(e)


if __name__ == "__main__":
    main()
