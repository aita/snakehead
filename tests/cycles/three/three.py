"""Three modules in one import cycle: ring_a imports ring_b, which imports ring_c, which
imports ring_a back. Each top prints as it runs: CPython's order of initialisation."""
import ring_a


def main() -> None:
    print(ring_a.total())
    print(ring_a.describe(ring_a.make()))


if __name__ == "__main__":
    main()
