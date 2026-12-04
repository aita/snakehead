"""for ... else and while ... else: the else block runs when the loop ends without a
break (of its own: a nested loop's break is that loop's; a break in a nested loop's else block
is the outer loop's); print()'s sep= and end= (None is the default), also to stderr."""
import sys


def find(xs: list[int], x: int) -> int:
    for i in range(len(xs)):
        if xs[i] == x:
            print("found at", i)
            break
    else:
        return -1
    return xs.index(x)


def first_square_above(n: int) -> int:
    k = 0
    while k * k <= n:
        k += 1
        if k > 100:
            break
    else:
        print("found without a break")
    return k * k


def main() -> None:
    print(find([3, 1, 4], 4), find([3, 1, 4], 9))
    print(first_square_above(10))
    for row in [[1, 2], [3, 4]]:
        for v in row:
            if v == 2:
                break
        else:
            print("row without 2:", row)
    for a in [1, 2, 3]:
        for b in [10, 20]:
            pass
        else:
            if a == 2:
                break
        print("after inner", a)
    else:
        print("not reached")
    none: list[int] = []
    for x in none:
        print(x)
    else:
        print("empty loop: else runs")
    n = 0
    while n < 3:
        n += 1
        if n == 2:
            continue
        print("n", n)
    else:
        print("while done", n)
    print("a", "b", "c", sep="-")
    print("no newline", end="")
    print(" ...then this")
    print(1, 2.5, True, None, sep=", ", end=".\n")
    print("x", "y", sep=None, end=None)
    print(1, 2, 3, sep="")
    print(end="")
    print("", end="|")
    print()
    for i in range(3):
        print(i, end=" " if i < 2 else "\n")
    print("to", "stderr", sep="_", end="!\n", file=sys.stderr)
    print("multi\nline", "text", sep="\n")
    print("last without newline", end="")


if __name__ == "__main__":
    main()
