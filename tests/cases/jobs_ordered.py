# env: SNAKEHEAD_JOB_THREADS=0
"""Jobs in the deterministic mode (the engine's docs/design/jobs-0.2.md, slice 2): with
SNAKEHEAD_JOB_THREADS=0 each job runs at its submit, on the caller's thread, so what the jobs print
comes in the order they were submitted, between the caller's own lines, the same each run and the
same as CPython's with the same setting. A line the caller began goes on with what the job prints."""
from snakehead import jobs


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
    print("main", end=": ")
    a = jobs.submit(count, "a", 3)
    print("submitted a", a.done())
    bs = [jobs.submit(count, f"b{k}", k + 1) for k in range(3)]
    cs = [jobs.submit(check, n) for n in [4, 7, 10]]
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
