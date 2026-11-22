"""int() and float() of strs with Python's syntax: whitespace, signs, underscores between
digits; `x is None or ...` narrowing x in the later operand. The last line parses a str that
is not an int literal (ValueError)."""
import sys


class Box:
    def __init__(self, v: int) -> None:
        self.v = v


def biggest(boxes: list[Box]) -> Box | None:
    best: Box | None = None
    for b in boxes:
        if best is None or b.v > best.v:
            best = b
    return best


def describe(b: Box | None) -> str:
    if b is None or b.v < 0:
        return "none or negative"
    return "box " + str(b.v)


def main() -> None:
    for s in ["42", " -7 ", "+3", "1_000", "0", "-0", "007", "9223372036854775807", "-9223372036854775808", "\t5\n"]:
        print(repr(s), int(s))
    for s in ["1.5", " -2e3 ", "1_0.2_5", "inf", "-Infinity", ".5", "5."]:
        print(repr(s), float(s))
    b = biggest([Box(3), Box(9), Box(4)])
    print(describe(b), describe(None), describe(Box(-1)))
    words = ["12", "x", "34"]
    print(int(words[0]) + int(words[2]), int(words[len(sys.argv)]))


if __name__ == "__main__":
    main()
