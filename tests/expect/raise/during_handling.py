# expect: During handling of the above exception
# expect-line: 17
# expect-cpython: ZeroDivisionError
"""A fault in a finally that runs with a fault's exception reports that one as its context, also
after a fault caught inside the finally (C1): CPython chains the ZeroDivisionError to the
IndexError."""


def run(xs: list[int], d: dict[str, int], z: int) -> int:
    try:
        return xs[9]
    finally:
        try:
            print(d["k"])
        except KeyError:
            print("inner caught")
        print(1 // z)


def main() -> None:
    print(run([1], {}, 0))


if __name__ == "__main__":
    main()
