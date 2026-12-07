# expect: RuntimeError: generator ignored GeneratorExit
"""close() by hand of a generator that yields again instead of finishing: CPython's RuntimeError
from close(), an exception (tests/cases/generator_errors.py catches it). Uncaught here: not a
case compared with CPython, whose traceback names the line of the close(), which Snakehead's
report may not (the raise is in the runtime) until E3."""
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
