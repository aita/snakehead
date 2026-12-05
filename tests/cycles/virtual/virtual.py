"""A read through a method of a subclass, in the cycle, of a class outside it (PR 4b review,
4c): K of vb is not bound yet when va calls vc.run_all(), so the check of Shown.m()'s read raises
CPython's NameError there."""
import vb


def main() -> None:
    print(vb.K)


if __name__ == "__main__":
    main()
