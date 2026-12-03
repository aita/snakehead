# expect: RuntimeError: generator ignored GeneratorExit
"""close() by hand of a generator that yields again instead of finishing: CPython raises
RuntimeError from close(), a fault here (no user exception names it). Not a case compared with
CPython: its traceback names the line of the close(), which Snakehead's may not (the check is in
the runtime)."""
from collections.abc import Generator


def stubborn() -> Generator[int, None, None]:
    try:
        yield 1
    finally:
        yield 2


def main() -> None:
    g = stubborn()
    print(next(g))
    g.close()
    print("not reached")


if __name__ == "__main__":
    main()
