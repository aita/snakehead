"""What the parser and the compiler of re make of the patterns given (tests/re_test.py).

Each argument is KIND:FLAGS:TEXT, KIND s (a str) or b (a bytes pattern), TEXT the characters'
numbers in hexadecimal, joined by dots. One line for each: the code, the groups and their names, or the error. With
d in place of the code's line, the tree and the code as re.DEBUG prints them.
"""
import sys

from re._compiler import dis, make_code
from re._constants import PatternError
from re._parser import parse


def text_of(numbers: str) -> str:
    if not numbers:
        return ""
    return "".join([chr(int(n, 16)) for n in numbers.split(".")])


def answer(kind: str, flags: int, text: str) -> str:
    try:
        p = parse(text, kind == "s", flags)
        code = make_code(p, flags)
    except PatternError as e:
        return f"PatternError {ascii_of(e.msg)} {ascii_of(str(e))} {e.pos} {e.lineno} {e.colno}"
    except ValueError as e:
        return f"ValueError {e}"
    except OverflowError as e:
        return f"OverflowError {e}"
    except RecursionError:
        return "RecursionError"
    names = ",".join([f"{ascii_of(k)}={v}" for k, v in p.state.groupdict.items()])
    return f"{flags | p.state.flags} {p.state.groups() - 1} {names} " + " ".join([str(w) for w in code])


def ascii_of(text: str) -> str:
    return text.replace("\n", "\\n").replace("\r", "\\r").encode("ascii", "backslashreplace").decode("ascii")


def main() -> None:
    for arg in sys.argv[1:]:
        parts = arg.split(":")
        kind = parts[0]
        flags = int(parts[1])
        text = text_of(parts[2])
        if kind == "d":
            p = parse(text, True, flags)
            p.dump()
            print()
            dis(make_code(p, flags))
        else:
            print(answer(kind, flags, text))


main()
