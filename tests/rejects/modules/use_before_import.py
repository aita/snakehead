# error: 18:1: g() uses late_obj, which the import at line 19 binds only later in the module's top
def load(flag: bool) -> int:
    if not flag:
        return 0
    from lib import late_obj

    return late_obj.P.v


def g() -> int:
    return late_obj.P.v


A = load(False)
# CPython raises NameError here: g() reads the module's name late_obj, which the import below
# binds (load()'s own import binds a local of load's, and did not run: it returned before it).
# Snakehead would read the variable before the module's initialisation.
B = g()
from lib import late_obj  # noqa: E402


def main() -> None:
    print(A, B)


if __name__ == "__main__":
    main()
