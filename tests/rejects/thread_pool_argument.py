# error: 11:27: expected str, got int
"""submit()'s arguments are checked against the function's parameters."""
from concurrent.futures import ThreadPoolExecutor


def f(a: int, b: str) -> int:
    return a + len(b)


with ThreadPoolExecutor(2) as ex:
    print(ex.submit(f, 1, 2).result())
