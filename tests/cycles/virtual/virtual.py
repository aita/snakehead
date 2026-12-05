"""A read through a method of a subclass, in the cycle, of a class outside it (PR 4b review):
CPython raises NameError, as K of vb is not bound yet when va calls vc.run_all()."""
import vb


def main() -> None:
    print(vb.K)


if __name__ == "__main__":
    main()
