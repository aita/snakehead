"""An IndexError and a KeyError of jobs, caught at result(), a submit after the shutdown, and a generator over a
range() past 64 bits."""

from concurrent.futures import InterpreterPoolExecutor
from collections.abc import Iterator


def bad(n: int) -> int:
    xs = [1, 2]
    return xs[n]


def key(k: str) -> int:
    return {"a": 1}[k]


def gen(a: int, b: int) -> Iterator[int]:
    for i in range(a, b):
        yield i


def main() -> None:
    try:
        InterpreterPoolExecutor(0)
    except ValueError as e:
        print(e)
    with InterpreterPoolExecutor(2) as ex:
        a = ex.submit(bad, 1)
        b = ex.submit(bad, 5)
        c = ex.submit(key, "z")
        print(a.result())
        for k in range(2):
            try:
                print(b.result() if k == 0 else c.result())
            except (IndexError, KeyError) as e:
                print(type(e).__name__, e)
    try:
        ex.submit(bad, 1)
    except RuntimeError as e:
        print(e)
    n = 0
    for v in gen(5, 10**30):
        n += v
        if v > 8:
            break
    print(n)


if __name__ == "__main__":
    main()
