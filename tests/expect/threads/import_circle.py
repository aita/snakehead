# expect: ValueError: ab ba
# expect-line: 28
"""Two threads that import a circle of modules from both ends do not wait for each other for ever.
(CPython finds the same circle, and now and then raises its _DeadlockError where it does.)"""

from threading import Thread


def from_a(out: list[str]) -> None:
    import circle_a

    out.append(circle_a.name + circle_a.other())


def from_b(out: list[str]) -> None:
    import circle_b

    out.append(circle_b.name + circle_b.other())


def main() -> None:
    out: list[str] = []
    ts = [Thread(target=from_a, args=(out,)), Thread(target=from_b, args=(out,))]
    for t in ts:
        t.start()
    for t in ts:
        t.join()
    raise ValueError(" ".join(sorted(out)))


if __name__ == "__main__":
    main()
