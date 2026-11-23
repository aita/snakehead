"""A program of two modules against a host API (snakehead.build's stub, found upward from it)."""
import totals
from counter import label, share, total


def main() -> None:
    t = totals.Tally("report")
    print(t.add_all([1, 2, 3]), t.add_all([10]), t.added, total())
    print(label(t.name), share(4))


if __name__ == "__main__":
    main()
