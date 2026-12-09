"""except ... as e reusing a parameter's or a local's name deletes it at the clause's end, as
CPython does, even where the clause assigned it: a read after the clause must assign it
again first (tests/rejects/except_as_parameter_after.py)."""


def parse(e: str) -> int:
    n = -1
    try:
        n = int(e)
    except ValueError as e:
        print("bad", str(e))
    e = "fallback"
    print("then", e)
    return n


def first(words: list[str]) -> str:
    w = "none"
    for x in words:
        try:
            return str(int(x))
        except ValueError as w:
            print("skip", x, str(w))
        w = "after " + x
        print("last", w)
    return "none"


def main() -> None:
    print(parse("3"), parse("x"))
    print(first(["a", "b", "7"]))


main()
