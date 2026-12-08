# expect: AttributeError: 'Problem' object has no attribute 'args'
# expect-line: 18
"""SPEC.md 4.3 row 14: hasattr() of a name the table of a class that is not closed lacks. An
exception class is not closed (CPython gives it args, add_note, with_traceback), so where the
table cannot prove the name absent, compiled code raises AttributeError (catchable) instead of
answering (P2); CPython answers True."""


class Problem(Exception):
    def __init__(self, code: int) -> None:
        super().__init__()
        self.code = code


def main() -> None:
    p = Problem(3)
    for name in ["code", "args"]:
        print(name, hasattr(p, name))


if __name__ == "__main__":
    main()
