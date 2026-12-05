"""A read of a module's variable from another module's function, while only that module is
still initialising (PR 4c): so_b is finished, so_a calls so_b.f() before it assigns x;
CPython's AttributeError, checked at run time and caught."""
import so_a


def main() -> None:
    print("main", so_a.x)


if __name__ == "__main__":
    main()
