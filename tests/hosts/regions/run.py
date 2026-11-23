"""The program's driver under CPython (regions_run.cpp is the compiled one): the generators
resumed one step per round, the garbage between rounds; CPython's own collector runs as it
likes."""
from collections.abc import Iterator

from regions import churn, held, outer, scoped


def main() -> None:
    gens: list[tuple[str, Iterator[int] | None]] = [("held", held(5)), ("scoped", scoped(7)), ("outer", outer(2))]
    churned = 0
    r = 0
    while any(g is not None for _, g in gens):
        for i, (name, g) in enumerate(gens):
            if g is None:
                continue
            try:
                print(name, next(g))
            except StopIteration:
                print(name, "done")
                gens[i] = (name, None)
        churned += churn(r)
        r += 1
    print("churned", churned)
    print("collector ok")


if __name__ == "__main__":
    main()
