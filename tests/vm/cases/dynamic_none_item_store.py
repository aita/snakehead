# snakehead: mode=python
"""None in a field or a parameter of a type `T | None`: an item stored into it or deleted from it, by CPython's texts."""


class C:
    def __init__(self) -> None:
        self.xs: list[int] | None = None
        self.d: dict[str, int] | None = None

    def fill(self) -> None:
        self.xs = [1, 2, 3]
        self.d = {"a": 1}

    def store(self) -> None:
        self.xs[1] = 9

    def store_key(self) -> None:
        self.d["b"] = 2

    def change(self) -> None:
        self.xs[1] += 1

    def delete(self) -> None:
        del self.xs[0]

    def delete_key(self) -> None:
        del self.d["a"]

    def delete_part(self) -> None:
        del self.xs[0:1]

    def read(self) -> None:
        print(self.xs[0])


def store(ys: list[int] | None) -> None:
    ys[0], y = 7, 8
    print(ys, y)


for full in [True, False]:
    c = C()
    if full:
        c.fill()
    for f in [c.store, c.store_key, c.change, c.delete, c.delete_key, c.delete_part, c.read]:
        try:
            f()
            print(c.xs, c.d)
        except TypeError as e:
            print(e)

store([1])
try:
    store(None)
except TypeError as e:
    print(e)
