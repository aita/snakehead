"""Operators added after the first slice: ** (int with a constant exponent, float), bitwise
& | ^ ~ << >> on ints, % and // on floats with CPython's signs, augmented forms of them;
assert; list, dict and set comprehensions (with conditions, several fors, a tuple target,
nested, as an assignment's or a return's value). The last assert fails (AssertionError)."""
import sys


def squares(n: int) -> list[int]:
    return [i * i for i in range(n)]


def evens_of(xs: list[int]) -> list[int]:
    out = [x for x in xs if x % 2 == 0]
    return out


def flags(bits: int) -> list[int]:
    return [1 if bits & (1 << i) else 0 for i in range(8)]


def main() -> None:
    print(2 ** 10, (-3) ** 3, 7 ** 0, 2 ** -2, 2.0 ** 0.5, 9 ** 0.5, (-8.0) ** 3)
    print(6 & 3, 6 | 3, 6 ^ 3, ~5, ~-1, 1 << 40, -1024 >> 3, 5 >> 70, -5 >> 70)
    print(7.5 % 2.0, -7.5 % 2.0, 7.5 % -2.0, 7.5 // 2.0, -7.5 // 2.0, 7 // 2.5, -0.0 % 3.0)
    x = 3
    x **= 4
    x <<= 2
    x &= 0xFF
    x |= 1
    x ^= 6
    x >>= 1
    f = 10.0
    f %= 3.0
    f //= 0.25
    f **= 2.0
    print(x, f)
    print(squares(5), evens_of([1, 2, 3, 4, 6]), flags(0b10110001))
    words = ["apple", "fig", "banana"]
    lengths = [len(w) for w in words if len(w) > 3]
    pairs = [i * 10 + j for i in range(3) for j in range(i)]
    ages = {"ann": 31, "bob": 42}
    names: list[str] = [k + "=" + str(v) for k, v in ages.items()]
    grid = [[r * 3 + c for c in range(3)] for r in range(2)]
    halves: list[float] = [n / 2 for n in [1, 2, 3]]
    print(lengths, pairs, names, grid, halves)
    squares_of = {w: len(w) for w in words if w != "fig"}
    initials = {w[0] for w in words}
    nested = {k: [v * i for i in range(3)] for k, v in ages.items()}
    mods = {x % 3 for x in range(10)}
    print(squares_of, sorted(initials), nested, len(mods))
    assert len(words) == 3, "three words"
    assert x > 0
    assert len(sys.argv) > 5, "needs " + str(5) + " arguments"


if __name__ == "__main__":
    main()
