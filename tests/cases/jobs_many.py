"""Many jobs: a job's heap is freed once the job has ended and its result was taken, or once
its Future is not kept (a submit whose value is not used), with no collection to wait for. So a
stand-alone program, which never collects, runs more jobs than there are heaps at once (16k),
and results that are containers and exceptions that leave a job still come back whole."""
from concurrent.futures import InterpreterPoolExecutor


class Odd(Exception):
    def __init__(self, n: int) -> None:
        super().__init__(f"odd {n}")
        self.n = n


def label(i: int) -> str:
    parts = [str(i * k) for k in range(4)]
    return "-".join(parts)


def pair(i: int, name: str) -> tuple[str, int]:
    return (name + str(i), i * 2)


def grid(n: int) -> list[list[str]]:
    return [[str(i), str(i * i)] for i in range(n)]


def even(i: int) -> int:
    if i % 2 == 1:
        raise Odd(i)
    return i


def tick(i: int) -> None:
    xs = [i, i + 1, i + 2]
    xs.clear()


def main() -> None:
    ex = InterpreterPoolExecutor()   # never shut down: the program waits for its jobs at exit
    total = 0
    for i in range(17000):
        total += len(ex.submit(label, i).result())
    print("labels", total)

    for i in range(17000):
        ex.submit(tick, i)   # not kept: its heap goes when it ends
    print("ticks submitted")

    waiting = [ex.submit(pair, i, "p") for i in range(500)]
    print("pairs", sum(j.result()[1] for j in waiting), waiting[499].result()[0], waiting[499].done())

    grids = [ex.submit(grid, n) for n in range(1, 60)]
    kept = [j.result() for j in grids]
    print("grids", sum(len(g) for g in kept), kept[-1][-1], grids[0].result() == kept[0])

    odd = 0
    seen = 0
    for i in range(300):
        j = ex.submit(even, i)
        try:
            seen += j.result()
        except Odd as e:
            odd += 1
            try:
                j.result()
            except Odd as again:
                if again.n == e.n == i:
                    seen += 1
    print("odds", odd, seen)


if __name__ == "__main__":
    main()
