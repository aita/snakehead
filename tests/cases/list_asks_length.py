"""list() and sorted() of an object take its iterator, then ask for its length."""

from collections.abc import Iterator


class L:
    def __init__(self, n: int) -> None:
        self.n = n

    def __len__(self) -> int:
        print("len")
        if self.n < 0:
            raise ValueError("no")
        return self.n

    def __iter__(self) -> Iterator[int]:
        print("iter")
        return iter([2, 1])


for n in [2, -1]:
    x = L(n)
    for k in range(9):
        print("--", n, k)
        try:
            if k == 0:
                print(list(x))
            elif k == 1:
                print(sorted(x))
            elif k == 2:
                print(tuple(x))
            elif k == 3:
                print(sorted(set(x)))
            elif k == 4:
                ys = [0]
                ys.extend(list(x))
                print(ys)
            elif k == 5:
                a, *b = x
                print(a, b)
            elif k == 6:
                print(list(x) + [5])
            elif k == 7:
                print(sum(x), max(x))
            else:
                print(",".join(str(i) for i in x), len(x))
        except ValueError as e:
            print(e)
