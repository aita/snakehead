# SPDX-License-Identifier: MIT
"""An assignment expression in a comprehension binds in the function around it; in a lambda, in the
lambda."""


def f(x: int) -> int:
    return x * x


def main() -> None:
    y, k, j, t, ln = 0, 0, 0, 0, 0
    print([y for x in range(6) if (y := f(x)) % 2 == 0], y)
    total = 0
    print([total := total + v for v in [1, 2, 3]], total)
    last = -1
    print(any((last := v) > 2 for v in [1, 2, 3, 4]), last)
    print(all((last := v) < 3 for v in [1, 2, 3, 4]), last)
    print({(k := v): k + 1 for v in range(3)}, k)
    print([[(j := a * b) for a in range(3)] for b in range(3)], j)
    print(sum((t := t0) for t0 in [1, 2, 3]), t)
    ys = [z := 5, z**2]
    print(ys, z)
    print(sorted([3, 1, 2], key=lambda q: (r := -q) + r))
    n = 0
    while n < 3 and (n := n + 1) != 2:
        print("n", n)
    print(n)
    words = ["a", "bb", "ccc"]
    print([w for w in words if (ln := len(w)) > 1 and ln < 3], ln)


y = 100
if __name__ == "__main__":
    y = 0
    main()
