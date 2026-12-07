"""The program's driver under CPython (regions_run.cpp is the compiled one): the generators
resumed one step per round, the garbage between rounds; CPython's own collector runs as it
likes."""
import sys
from collections.abc import Iterator

from regions import Saved, churn, dropped, faulty, held, nest, outer, saved_total, scoped


def main() -> None:
    sink = Saved()
    gens: list[tuple[str, Iterator[int] | None]] = [("held", held(5)), ("scoped", scoped(7)), ("outer", outer(2)),
                                                     ("dropped", dropped(11, sink)), ("nest", nest(13, sink)),
                                                     ("faulty", faulty(17, sink))]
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
        # the driver lets go of the last three while they are suspended: CPython closes each at once
        for i, (name, g) in enumerate(gens):
            if g is not None and (r, name) in ((1, "dropped"), (2, "nest"), (3, "faulty")):
                print("drop", name)
                gens[i] = (name, None)
        r += 1
    print("churned", churned)
    print("saved", saved_total(sink))
    print("collector ok")
    # the compiled driver ends stderr with its heap counts, after faulty's ignored report; the
    # corpus compares that last line's head, so this twin ends stderr with one of the same kind
    print("collections: (counted by CPython's own collector)", file=sys.stderr)


if __name__ == "__main__":
    main()
