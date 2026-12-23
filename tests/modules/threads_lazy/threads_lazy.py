"""Imports made by several threads at once: one runs the module's top, the others wait for it; two
threads that import a cycle of modules from both ends do not wait for each other for ever."""
from threading import Thread


def first(out: list[str]) -> None:
    import slowmod

    out.append(slowmod.report())


def from_a(out: list[str]) -> None:
    import circle_a

    out.append(circle_a.name + circle_a.other())


def from_b(out: list[str]) -> None:
    import circle_b

    out.append(circle_b.name + circle_b.other())


def main() -> None:
    out: list[str] = []
    ts = [Thread(target=first, args=(out,)) for _ in range(4)]
    ts += [Thread(target=from_a, args=(out,)), Thread(target=from_b, args=(out,))]
    for t in ts:
        t.start()
    for t in ts:
        t.join()
    print(sorted(out))


if __name__ == "__main__":
    main()
