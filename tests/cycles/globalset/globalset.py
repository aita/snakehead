"""A variable set through `global` by a function another module calls while its module is still
initialising (PR 4c): gs_b reads gs_a.x after gs_a.setx() ran, before gs_a's top assigns x;
CPython finds it bound, and so does the check (a flag set at every store)."""
import gs_a


def main() -> None:
    print("main", gs_a.x)


if __name__ == "__main__":
    main()
