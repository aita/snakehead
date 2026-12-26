# SPDX-License-Identifier: MIT
"""What a job gave stays until result() takes it, whatever the caller's collections free meanwhile."""
import gc
from concurrent.futures import Future, InterpreterPoolExecutor


class Tally:
    def __init__(self, name: str, parts: list[int]) -> None:
        self.name = name
        self.parts = parts


def tally(name: str, n: int) -> Tally:
    return Tally(name + " done", [i * i for i in range(n)])


def label(name: str, n: int) -> str:
    return f"{name}:{n}"


def broken(name: str) -> int:
    raise ValueError("no " + name)


def churn(n: int) -> int:
    total = 0
    for turn in range(3):
        rows = [[str(i), str(i * turn)] for i in range(n)]
        gc.collect()
        total += len(rows)
    return total


def main() -> None:
    with InterpreterPoolExecutor(max_workers=1) as ex:
        tallies: list[Future[Tally]] = [ex.submit(tally, f"job {i}", 5 + i) for i in range(20)]
        labels = [ex.submit(label, f"text {i}", i) for i in range(20)]
        bad = ex.submit(broken, "luck")
        print(churn(500))
        for t in tallies:
            got = t.result()
            print(got.name, sum(got.parts), end="; ")
        print()
        print([x.result() for x in labels])
        try:
            bad.result()
        except ValueError as e:
            print("ValueError:", e)


if __name__ == "__main__":
    main()
