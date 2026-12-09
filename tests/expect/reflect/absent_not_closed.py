# expect: TypeError: cannot answer for 'args': 'Problem' is not a closed class (SPEC.md 4.3)
# expect-line: 19
"""SPEC.md 4.3 row 14: hasattr() of a name the table of a class that is not closed lacks. An
exception class is not closed (CPython gives it args, add_note, with_traceback), so where the
table cannot prove the name absent, compiled code raises a TypeError of its own (catchable) that
says it cannot answer, never AttributeError, which hasattr() never raises (review); CPython
answers True."""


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
