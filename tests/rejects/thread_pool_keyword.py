# error: 10:27: submit() passes its arguments by position here: write a lambda, or a function that makes the call with its keywords
from concurrent.futures import ThreadPoolExecutor


def f(a: int, b: str) -> int:
    return a + len(b)


with ThreadPoolExecutor(2) as ex:
    print(ex.submit(f, 1, b="x").result())
