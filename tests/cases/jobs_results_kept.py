# SPDX-License-Identifier: MIT
"""Results that wait in their Futures while other jobs and the program make garbage: lists, objects, an exception. (With one heap for all,
the mini collector's, what a job left has to be found through its Future until result() takes it, and the Future itself while its job runs at
the submit: tests/corpus_test.py --gc-mini.)"""

from concurrent.futures import InterpreterPoolExecutor


def rows(first: int, count: int) -> list[str]:
    out: list[str] = []
    for i in range(first, first + count):
        out.append("".join([str((i * k) % 10) for k in range(40)]))
    return out


def table(n: int) -> dict[str, list[int]]:
    return {f"key {i}": [i, i * i] for i in range(n)}


def fails(n: int) -> list[str]:
    made = rows(n, 20)
    raise ValueError(f"{len(made)} rows of {n}: {made[1]}")


def garbage(n: int) -> int:
    total = 0
    for i in range(n):
        total += len([str(i), str(i + 1), str(i + 2)])
    return total


def main() -> None:
    with InterpreterPoolExecutor() as ex:
        lists = [ex.submit(rows, k * 5, 5) for k in range(6)]
        tables = [ex.submit(table, 10 + k) for k in range(4)]
        failing = ex.submit(fails, 3)
        for k in range(4):
            print(ex.submit(garbage, 20000 + k).result())
        print(garbage(6000))
        for a in lists:
            print(a.result())
        for b in tables:
            t = b.result()
            print(len(t), sum(v[1] for v in t.values()), t["key 9"])
        try:
            failing.result()
        except ValueError as e:
            print("ValueError:", e)
        print(garbage(3000))
        print(lists[0].result() == rows(0, 5), lists[5].result()[4])


if __name__ == "__main__":
    main()
