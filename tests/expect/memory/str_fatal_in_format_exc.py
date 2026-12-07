# expect: out of memory
# expect-not: after
"""SPEC.md 4.3, 4.8: a fatal error inside an exception class's own __str__ stops the script, also
when traceback.format_exc() is the caller: the text is not written with <exception str() failed>
and the code after the call never runs (it would write to stderr)."""

import sys
import traceback


class Big(Exception):
    def __init__(self, n: int) -> None:
        super().__init__()
        self.n = n

    def __str__(self) -> str:
        xs = [0] * self.n
        return str(len(xs))


def main() -> None:
    try:
        raise Big(1 << 36)
    except Big:
        text = traceback.format_exc()
        print(text, "after", file=sys.stderr)


if __name__ == "__main__":
    main()
