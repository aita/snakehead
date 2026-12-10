# env: SNAKEHEAD_MAX_WORKERS=0
"""Jobs in the deterministic mode (SPEC.md 5.3): with SNAKEHEAD_MAX_WORKERS=0 an executor made
with max_workers=None runs each job at its submit, on the caller's thread, so what the jobs print
comes in the order they were submitted, between the caller's own lines, the same each run and the
same as CPython's with the same setting. A line the caller began goes on with what the job prints."""
from concurrent.futures import InterpreterPoolExecutor


class Odd(Exception):
    def __init__(self, n: int) -> None:
        super().__init__()
        self.n = n


def count(name: str, n: int) -> list[int]:
    print(name, "starts", end="; ")
    out: list[int] = []
    for i in range(n):
        print(i, end=" " if i < n - 1 else "\n")
        out.append(i * i)
    return out


def check(n: int) -> int:
    print("check", n)
    if n % 2 == 1:
        raise Odd(n)
    return n // 2


def main() -> None:
    ex = InterpreterPoolExecutor()
    print("main", end=": ")
    a = ex.submit(count, "a", 3)
    print("submitted a", a.done())
    bs = [ex.submit(count, f"b{k}", k + 1) for k in range(3)]
    cs = [ex.submit(check, n) for n in [4, 7, 10]]
    print("all submitted")
    for c in reversed(cs):
        try:
            print("half", c.result())
        except Odd as err:
            print("odd", err.n)
    for b in bs:
        print(sum(b.result()))
    print(a.result())


if __name__ == "__main__":
    main()
