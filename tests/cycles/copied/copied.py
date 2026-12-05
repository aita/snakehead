"""A variable imported from a module of the cycle that its top assigns again later (PR 4c,
D6): CPython's `from m import x` copies the value it has when the import runs."""
import counter_a


def main() -> None:
    print(counter_a.count)


if __name__ == "__main__":
    main()
