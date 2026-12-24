"""Jobs by the support package's name for them (docs/concurrency.md, Jobs): snakehead.futures gives the
same InterpreterPoolExecutor and Future as concurrent.futures, `as` another name and mixed with
it too. A job's result is an instance of a class of this module."""
from concurrent.futures import Future as StandardFuture

from snakehead.futures import Future, InterpreterPoolExecutor
from snakehead.futures import InterpreterPoolExecutor as Pool


class Tally:
    def __init__(self, name: str, total: int) -> None:
        self.name = name
        self.total = total


class Refused(Exception):
    pass


def tally(name: str, n: int) -> Tally:
    if n < 0:
        raise Refused(name)
    return Tally(name, sum(range(n)))


def show(f: Future[Tally]) -> None:
    try:
        t = f.result()
        print(t.name, t.total)
    except Refused as e:
        print("refused", e)


def main() -> None:
    with InterpreterPoolExecutor(2) as ex:
        jobs = [ex.submit(tally, f"n{k}", k * 100) for k in range(-1, 3)]
        for f in jobs:
            show(f)
    with Pool() as pool:
        g: StandardFuture[Tally] = pool.submit(tally, "last", 7)
        show(g)


if __name__ == "__main__":
    main()
