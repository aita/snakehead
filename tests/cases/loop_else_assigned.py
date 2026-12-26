# SPDX-License-Identifier: MIT
"""A name that every break of a loop and the loop's else give a value has one after the loop."""


def index(xs: list[int], u: int) -> int:
    for i in range(len(xs)):
        if u < xs[i]:
            at = i
            break
    else:
        at = len(xs)
    return at


def first(xs: list[str], prefix: str) -> str:
    for x in xs:
        if x.startswith(prefix):
            break
    else:
        return "none"
    return x


def nested(rows: list[list[int]], n: int) -> str:
    for row in rows:
        for v in row:
            if v == n:
                found = f"in {row}"
                break
        else:
            if len(row) > 3:
                found = "long"
                break
            continue
        break
    else:
        found = "nowhere"
    return found


def halves(n: int) -> tuple[int, int]:
    steps = 0
    while n > 1:
        if n % 2:
            left = n
            break
        n //= 2
        steps += 1
    else:
        left = 0
    return left, steps


def tried(xs: list[str]) -> int:
    for x in xs:
        try:
            n = int(x)
            break
        except ValueError:
            continue
        finally:
            print("tried", x)
    else:
        n = -1
    return n


def main() -> None:
    print([index([1, 3, 5], u) for u in range(7)])
    print(first(["ab", "cd"], "c"), first([], "c"))
    print(nested([[1], [2, 3]], 3), nested([[1, 2, 3, 4], [5]], 5), nested([[1]], 9))
    print(halves(12), halves(8))
    print(tried(["a", "7"]), tried(["b"]))


if __name__ == "__main__":
    main()
