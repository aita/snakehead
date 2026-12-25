"""An object that only a bound method given to a Thread names (threads_unshared.py has the other ways)."""

from threading import Thread


class Held:
    def __init__(self) -> None:
        self.n = 0


class Bound:
    def __init__(self) -> None:
        self.held = Held()

    def go(self) -> None:
        self.held.n += 1


class Own:
    def __init__(self, n: int) -> None:
        self.n = n


def main() -> None:
    b = Bound()
    t = Thread(target=b.go)
    t.start()
    t.join()
    own = [Own(i) for i in range(10)]
    print(b.held.n, sum(o.n for o in own))


main()
