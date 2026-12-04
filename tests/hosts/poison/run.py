"""The program's driver under CPython (poison_run.cpp is the compiled one). CPython has no
freed cell to read: it prints what the compiled driver prints when the cell holds the pattern."""
from poison import make


def main() -> None:
    make(7)
    print("freed cell poisoned")


if __name__ == "__main__":
    main()
