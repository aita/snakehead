"""A parameter and a local whose names the except clauses do not reuse (an except ... as name
is deleted at the clause's end: tests/rejects/except_as_parameter_after.py and
except_as_parameter_assigned.py), so they are read and assigned after the clause."""


def parse(e: str) -> int:
    n = -1
    try:
        n = int(e)
    except ValueError as err:
        print("bad", str(err))
    e = "fallback"
    print("then", e)
    return n


def first(words: list[str]) -> str:
    w = "none"
    for x in words:
        try:
            return str(int(x))
        except ValueError as err:
            print("skip", x, str(err))
        w = "after " + x
        print("last", w)
    return "none"


def main() -> None:
    print(parse("3"), parse("x"))
    print(first(["a", "b", "7"]))


main()
