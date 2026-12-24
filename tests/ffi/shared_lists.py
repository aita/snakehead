"""snakehead.ffi: C arrays made of a list that another thread changes meanwhile hold what the list held at one
moment, and nothing is written past their end (tests/ffi_test.py compares the output with CPython's)."""
from threading import Event, Thread

from _tiny import ffi

NUMBERS: list[int] = []


def change(done: Event) -> None:
    for k in range(4000):
        NUMBERS.extend([1] * 64)
        if k % 5 == 4:
            NUMBERS.clear()
    done.set()


def make(done: Event, wrong: list[int]) -> None:
    while not done.is_set():
        p = ffi.new("int[]", NUMBERS)
        n = len(p)
        total = 0
        for i in range(n):
            total += p[i]
        if n % 64 != 0 or total != n:
            wrong.append(n)


def main() -> None:
    done = Event()
    wrong: list[int] = []
    ts = [Thread(target=make, args=(done, wrong)) for _ in range(2)] + [Thread(target=change, args=(done,))]
    for t in ts:
        t.start()
    for t in ts:
        t.join()
    print(len(wrong), len(NUMBERS))


if __name__ == "__main__":
    main()
