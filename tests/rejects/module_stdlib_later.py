# error: 7:1: f() uses math, which the import at line 8 binds only later
def f() -> float:
    return math.sqrt(4.0)


# CPython raises NameError here: f() reads math, which is imported below
X = f()
import math  # noqa: E402


def main() -> None:
    print(X)


if __name__ == "__main__":
    main()
