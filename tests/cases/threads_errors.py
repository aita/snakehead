"""Errors on threads: caught there, left uncaught (reported, and the program goes on), SystemExit,
recursion's own depth per thread, and a subclass of Thread."""
import sys
from threading import Event, Lock, Thread


class Oops(Exception):
    pass


def divide(out: list[str], n: int) -> None:
    total = 0
    for i in range(200):
        try:
            total += n // (i % 2)
        except ZeroDivisionError:
            total += 1
    try:
        out[1000] = "x"
    except IndexError as e:
        out.append(f"{total} {e}")


def deep(n: int) -> int:
    return 0 if n == 0 else 1 + deep(n - 1)


def endless(n: int) -> int:
    return endless(n + 1) + 1


def recurse(out: list[str], gate: Event) -> None:
    gate.wait()
    out.append(str(deep(800)))
    try:
        endless(0)
    except RecursionError:
        out.append("recursion")


def leave(done: Event) -> None:
    try:
        sys.exit(3)
    finally:
        done.set()


class Worker(Thread):
    def __init__(self, n: int) -> None:
        super().__init__(name=f"worker {n}")
        self.n = n
        self.result = 0

    def run(self) -> None:
        for i in range(self.n):
            self.result += i


def chain(lock: Lock) -> None:
    with lock:
        try:
            raise Oops("first")
        except Oops as e:
            raise ValueError("second") from e


def main() -> None:
    out: list[str] = []
    ts = [Thread(target=divide, args=(out, i)) for i in range(4)]
    for t in ts:
        t.start()
    for t in ts:
        t.join()
    for line in sorted(out):
        print(line)
    out = []
    gate = Event()
    ts = [Thread(target=recurse, args=(out, gate)) for _ in range(3)]
    for t in ts:
        t.start()
    gate.set()
    for t in ts:
        t.join()
    print(sorted(out))
    done = Event()
    t = Thread(target=leave, args=(done,))
    t.start()
    t.join()
    print("left", done.is_set(), t.is_alive())
    ws = [Worker(n) for n in (10, 100, 1000)]
    for w in ws:
        w.start()
    for w in ws:
        w.join()
    print([(w.name, w.result) for w in ws])
    lock = Lock()
    t = Thread(target=chain, args=(lock,), name="chained")
    t.start()
    t.join()
    print("after", lock.locked())
    try:
        t.start()
    except RuntimeError as e:
        print(e)
    try:
        Thread(target=chain, args=(lock,)).join()
    except RuntimeError as e:
        print(e)


if __name__ == "__main__":
    main()
