"""functools.cache and lru_cache called by several threads at once: every call gives its value, whatever
another one stores, moves or drops meanwhile (CPython's cache is one C object; a value may be
computed twice in both). A cached method is keyed by its object, whose class has no __hash__."""
from functools import cache, lru_cache
from threading import Thread


@lru_cache(maxsize=8)
def small(n: int) -> str:
    return "value " + str(n)


@cache
def every(n: int) -> int:
    return n if n < 2 else every(n - 1) + n


class Shape:
    def __init__(self, side: int) -> None:
        self.side = side

    @cache
    def area(self, times: int) -> int:
        return self.side * self.side * times


SHAPES: list[Shape] = [Shape(i) for i in range(20)]


def work(seed: int, bad: list[str]) -> None:
    for i in range(1500):
        n = (i * seed) % 11
        if small(n) != "value " + str(n):
            bad.append("small")
        if every(n * 3) != (n * 3) * (n * 3 + 1) // 2:
            bad.append("every")
        s = SHAPES[(i * seed) % 20]
        if s.area(n) != s.side * s.side * n:
            bad.append("area")


def main() -> None:
    bad: list[str] = []
    ts = [Thread(target=work, args=(k, bad)) for k in (1, 3, 5, 7)]
    for t in ts:
        t.start()
    for t in ts:
        t.join()
    info = small.cache_info()
    print(bad, info.currsize <= 8, info.hits + info.misses, every.cache_info().currsize)


if __name__ == "__main__":
    main()
