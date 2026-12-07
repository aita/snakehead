# expect: out of memory
# expect: Big: <exception str() failed>
"""SPEC.md 4.8: the report of an uncaught exception whose own __str__ hits a fatal error: the
fatal error's message, then the report with CPython's <exception str() failed> (status 1)."""


class Big(Exception):
    def __init__(self, n: int) -> None:
        super().__init__()
        self.n = n

    def __str__(self) -> str:
        xs = [0] * self.n
        return str(len(xs))


def main() -> None:
    raise Big(1 << 36)


if __name__ == "__main__":
    main()
