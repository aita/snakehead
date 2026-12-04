# error: 11:1: g() uses late_obj, which the import at line 12 binds only later in the module's top
from lib import uses_late


def g() -> int:
    return late_obj.P.v


# CPython raises NameError here: uses_late's top ran late_obj's, but this module binds the name
# late_obj only at the import below
B = g()
from lib import late_obj  # noqa: E402


def main() -> None:
    print(B, uses_late.V)


if __name__ == "__main__":
    main()
