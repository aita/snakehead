"""A Future and an executor used by several threads: each gets the result, or what the job raised,
however many ask at once; and a job that runs on the caller's own thread, under a key function."""
from concurrent.futures import Future, InterpreterPoolExecutor
from threading import Lock, Thread


class Node:
    def __init__(self, n: int, next: Node | None) -> None:
        self.n = n
        self.next = next


def job(n: int) -> list[str]:
    return [f"r{i}" for i in range(n)]


def small(n: int) -> str:
    return "s" * n


def fails(n: int) -> int:
    if n % 2 == 0:
        raise ValueError(f"no {n}")
    return [1, 2][n + 5]


def take(f: Future[list[str]], g: Future[str], out: list[int]) -> None:
    for _ in range(3):
        out.append(len(f.result()) + len(g.result()))
        if not f.done() or not g.done():
            out.append(-1)


def watch(f: Future[list[str]], out: list[int]) -> None:
    n = 0
    while not f.done():
        n += 1
        if n % 64 == 0:
            out.append(0)
    out.append(len(f.result()))


def take_error(f: Future[int], out: list[str]) -> None:
    try:
        f.result()
        out.append("nothing")
    except ValueError as e:
        out.append(str(e))
    except IndexError as e:
        out.append(str(e))


def submits(pool: InterpreterPoolExecutor, k: int, lock: Lock, out: list[int]) -> None:
    fs = [pool.submit(job, k + i) for i in range(20)]
    total = sum(len(f.result()) for f in fs)
    with lock:
        out.append(total)


def churn(out: list[int]) -> None:
    for k in range(30):
        head: Node | None = None
        for i in range(200):
            head = Node(i, head)
        assert head is not None
        out.append(head.n)


def by_result(pool: InterpreterPoolExecutor, xs: list[int]) -> list[int]:
    return sorted(xs, key=lambda x: len(pool.submit(job, x).result()))


def main() -> None:
    out: list[int] = []
    seen: list[int] = []
    errors: list[str] = []
    with InterpreterPoolExecutor(2) as pool:
        for k in range(20):
            f = pool.submit(job, 500 + k)
            g = pool.submit(small, k)
            e = pool.submit(fails, k)
            ts = [Thread(target=take, args=(f, g, out)) for _ in range(3)]
            ts.append(Thread(target=watch, args=(f, seen)))
            ts += [Thread(target=take_error, args=(e, errors)) for _ in range(2)]
            for t in ts:
                t.start()
            for t in ts:
                t.join()
    print(len(out), sum(out), min(out), sum(seen))
    print(len(errors), sorted(set(errors)))

    totals: list[int] = []
    made: list[int] = []
    lock = Lock()
    with InterpreterPoolExecutor(2) as pool:
        ts = [Thread(target=submits, args=(pool, 10 * k, lock, totals)) for k in range(4)]
        ts += [Thread(target=churn, args=(made,)) for _ in range(2)]
        for t in ts:
            t.start()
        print(by_result(pool, [(i * 37) % 41 for i in range(41)]) == [i for i in range(41)])
        for t in ts:
            t.join()
    print(sorted(totals), len(made), sum(made))


if __name__ == "__main__":
    main()
