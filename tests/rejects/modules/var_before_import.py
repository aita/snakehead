# error: 8:1: helper() uses late_obj, which the import at line 9 binds only later in the module's top
def helper() -> int:
    return late_obj.P.v


# CPython raises NameError here: late_obj is imported only below, and so its top has not run
# (Snakehead would read the variable before the module's initialisation)
Y = helper()
from lib import late_obj  # noqa: E402


def main() -> None:
    print(Y)


if __name__ == "__main__":
    main()
