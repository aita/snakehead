"""A variable imported from a module of the cycle that its top assigns again later (PR 4c,
D6): `from m import x` copies the value it has when the import runs, as CPython's does, so
counter_b keeps 0 while counter_a's count becomes 5."""
import counter_a
import counter_b


def main() -> None:
    print(counter_a.count, counter_a.seen, counter_b.current())


if __name__ == "__main__":
    main()
