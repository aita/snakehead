"""Thread's own state: its number is there before it runs, its name, its timeouts."""
from threading import Condition, Event, Lock, RLock, Thread, get_ident
from textwrap import dedent as last_part


class Selfish(Thread):
    def __init__(self) -> None:
        super().__init__()
        self.said: list[str] = []

    def run(self) -> None:
        self.said.append(f"{self.ident == get_ident()} {self.is_alive()}")
        try:
            self.join()
        except RuntimeError as e:
            self.said.append(str(e))


def nothing() -> None:
    pass


def one(x: str) -> None:
    pass


def said(e: BaseException) -> str:
    # (an OverflowError's text is not the same in every 3.14.x)
    return "OverflowError" if isinstance(e, OverflowError) else f"{type(e).__name__}: {e}"


def main() -> None:
    for _ in range(50):
        s = Selfish()
        assert s.ident is None and not s.is_alive()
        s.start()
        s.join()
        assert s.said == ["True True", "cannot join current thread"], str(s.said)

    lock = Lock()
    a = Thread(target=nothing, name="")
    b = Thread(target=one, args=("x",), name="mine")
    c = Thread(target=last_part, args=("x",))
    b.name += "!"
    print(a.name.split(" ")[-1], b.name, c.name.split(" ")[-1])

    big = 1e30
    a.start()
    for timeout in (big, float("nan"), float("inf")):
        try:
            a.join(timeout)
        except (ValueError, OverflowError) as e:
            print(said(e))
        try:
            lock.acquire(True, timeout)
        except (ValueError, OverflowError) as e:
            print(said(e))
        try:
            RLock().acquire(True, timeout)
        except (ValueError, OverflowError) as e:
            print(said(e))
        try:
            Event().wait(timeout)
        except (ValueError, OverflowError) as e:
            print(said(e))
    a.join(-5.0)
    try:
        lock.acquire(False, big)
    except (ValueError, OverflowError) as e:
        print(said(e))
    cond = Condition(lock)
    with cond:
        print(cond.wait(0.001), lock.locked())
    print(lock.locked())


if __name__ == "__main__":
    main()
