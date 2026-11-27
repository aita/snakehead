# expect: TypeError: reflection cannot answer for 'args': 'Problem' is not a closed class
# expect-line: 17
"""section 6: hasattr() of a name the table of a class that is not closed lacks. An
exception class is not closed (CPython gives it args, add_note, with_traceback), so where the
table cannot prove the name absent, compiled code faults instead of answering (P2)."""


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
