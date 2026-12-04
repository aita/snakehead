# A base method named items, keys or values called through super() in a for loop's
# header: a base method's call, not a dict view
from collections.abc import Iterator


class A:
    def items(self) -> Iterator[int]:
        yield 1
        yield 2

    def keys(self) -> list[str]:
        return ["a", "b"]

    def values(self) -> Iterator[float]:
        yield 0.5


class B(A):
    def items(self) -> Iterator[int]:
        for x in super().items():
            yield x * 10

    def total(self) -> int:
        t = 0
        for x in super().items():
            t += x
        return t

    def names(self) -> str:
        out = ""
        for k in super().keys():
            out += k
        return out

    def halves(self) -> list[float]:
        return [v for v in super().values()]


def main() -> None:
    b = B()
    tens = [x for x in b.items()]
    print(b.total(), tens, b.names(), b.halves())
    d = {"x": 1}
    for k, v in d.items():
        print(k, v)


if __name__ == "__main__":
    main()
