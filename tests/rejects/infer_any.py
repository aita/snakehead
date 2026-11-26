# error: 5:7: cannot write the type of parameter x of f: it would be Any, which inference never writes
from typing import Any


def f(x):
    return x


def main():
    v: Any = 1
    print(f(v) is None)


if __name__ == "__main__":
    main()
