"""Generators beyond one yield in one loop.

`grid` has three yields, one of them inside nested loops with a `continue`.
`numbered` yields inside `try`/`finally`: run to the end, the finally runs when
the loop is done; stopped early by `break`, it runs right away (CPython closes
the generator when the loop lets go of it); and a fault inside the generator
runs it on the way out, before the program stops.

    python paths.py
"""
from collections.abc import Iterator


def grid(w: int, h: int) -> Iterator[int]:
    for y in range(h):
        yield -1
        for x in range(w):
            if (x + y) % 3 == 0:
                continue
            yield y * w + x
    yield -2


def numbered(lines: list[str], last: int) -> Iterator[str]:
    print("open")
    try:
        for i in range(last):
            yield f"{i}: {lines[i]}"
    finally:
        print("close")


def main() -> None:
    total = 0
    for v in grid(4, 3):
        if v == -1:
            print("row")
        elif v == -2:
            print("end")
        else:
            total += v
            print(" ", v)
    print("total", total)

    lines = ["alpha", "beta", "gamma"]
    for line in numbered(lines, 3):
        print(line)

    seen = 0
    for line in numbered(lines, 3):
        print(line)
        seen += 1
        if seen == 2:
            break
    print("after break")

    for line in numbered(lines, 5):
        print(line)


if __name__ == "__main__":
    main()
