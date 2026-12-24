"""ParamSpec decorators whose variables several threads use, one assigned in a block."""

from collections.abc import Callable
from threading import Lock, Thread
from time import perf_counter


def locked[**P, R](f: Callable[P, R]) -> Callable[P, R]:
    lock = Lock()
    calls = 0
    total = 0.0
    seen: dict[str, int] = {}
    pair = [calls, len(seen)]
    pair.append(STEP)

    def wrapper(*args: P.args, **kwargs: P.kwargs) -> R:
        nonlocal total
        start = perf_counter()
        with lock:
            if STEP > 0:
                if True:
                    nonlocal calls
                calls += STEP
            seen[f.__name__] = calls
            pair[0] += 1
            if calls % 50 == 0:
                print(f.__name__, seen, pair)
        try:
            return f(*args, **kwargs)
        finally:
            total += perf_counter() - start
            assert total >= 0

    return wrapper


STEP = 1


@locked
def work(k: int) -> None:
    global done
    done += k


@locked
def other(k: int, pair: int, total: str) -> str:
    return total * (k + pair)


done = 0


def run() -> None:
    for _ in range(25):
        work(0)


def main() -> None:
    ts = [Thread(target=run) for _ in range(4)]
    for t in ts:
        t.start()
    for t in ts:
        t.join()
    work(5)
    print(other(1, pair=1, total="x"), done)


main()
