"""An import made by several threads at once: one runs the module's top, the others wait for it."""
from threading import Thread


def first(out: list[str]) -> None:
    import slowmod

    out.append(slowmod.report())


def main() -> None:
    out: list[str] = []
    ts = [Thread(target=first, args=(out,)) for _ in range(4)]
    for t in ts:
        t.start()
    for t in ts:
        t.join()
    print(sorted(out))


if __name__ == "__main__":
    main()
