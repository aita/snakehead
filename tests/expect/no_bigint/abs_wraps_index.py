# expect: IndexError: list index out of range
# expect-not: read
# expect-line: 12
"""abs(-2**63) is -2**63 where an int is 64 bits that wrap (SPEC.md 3.3), so that `abs(x) < len(xs)` does not prove
abs(x) an index of xs (docs/design/relations.md): its check is kept. CPython's abs() is 2**63, which is no index."""


def f(x: int, xs: list[int]) -> int:
    y = abs(x)
    if y < len(xs):
        print("wrapped")
        return xs[y]
    return -1


def main() -> None:
    f(3, [1, 2, 3])
    print("read", f(-9223372036854775807 - 1, [1, 2, 3]))


if __name__ == "__main__":
    main()
