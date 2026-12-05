"""A variable a module's top assigns inside an if before its import of the other module of the
cycle (PR 4c): its flag is set by then, so the other module's read finds it bound."""
import fo_a


def main() -> None:
    print("main", fo_a.total)


if __name__ == "__main__":
    main()
