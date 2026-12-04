"""Module variables assigned on some paths of the top, read by functions where every path that
ran assigned them (the flag set), beside ones every path assigns (no flag): a loop's target, a
branch, a try's handler, a with's target, and a main guard that assigns before calling main."""
import sys


class Skip(Exception):
    pass


def parse(s: str) -> int:
    if s == "x":
        raise Skip()
    return len(s)


if len(sys.argv) < 100:
    MODE: str = "short"
else:
    OTHER: str = "long"
for ITEM in [1, 2, 3]:
    pass
try:
    VALUE: int = parse("x")
except Skip:
    VALUE = -1
WHOLE: list[int] = []
if len(sys.argv) >= 0:
    WHOLE.append(1)


def report() -> str:
    return f"{MODE} {ITEM} {VALUE} {WHOLE}"


def main() -> None:
    print(report(), CFG)


if __name__ == "__main__":
    CFG: int = 3
    main()
