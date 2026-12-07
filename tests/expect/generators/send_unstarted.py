# expect: TypeError: can't send non-None value to a just-started generator
"""send() of a value to a generator that has not started: CPython's TypeError, an exception
(tests/cases/generator_errors.py catches it). Uncaught here: CPython's traceback names the line of
the send, which Snakehead's report may not (the raise is in the runtime) until E3, so this is not a
case compared with CPython."""
from collections.abc import Generator


def echo() -> Generator[int, int, None]:
    while True:
        x = yield 0
        print("got", x)


def main() -> None:
    g = echo()
    print(g.send(5))


if __name__ == "__main__":
    main()
