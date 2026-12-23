"""A big int where CPython wants a float, a text, an index, a bound or a count: what raises does so
where it stands (the statements after it do not run), with CPython's exception and text."""
from collections.abc import Callable


def big(n: int) -> int:
    return -(2**63) - n


def huge() -> int:
    return 10**400


def digits() -> int:
    return 10**5000


def show(name: str, f: Callable[[], str]) -> None:
    try:
        print(name, f())
    except Exception as e:
        print(name, type(e).__name__, e)


def as_float() -> str:
    y = float(huge())
    print("after")
    return str(y)


def divided() -> str:
    y = huge() / 3
    print("after")
    return str(y)


def mixed() -> str:
    y = 1.5
    y += huge()
    print("after")
    return str(y)


def in_list() -> str:
    ys = [float(k) for k in [1, huge()]]
    print("after")
    return str(ys)


def as_text() -> str:
    s = str(digits())
    print("after")
    return s


def in_finally() -> str:
    try:
        try:
            y = float(huge())
            print("after")
        finally:
            print("finally")
    except OverflowError as e:
        return f"caught {e}"
    return str(y)


def slices() -> str:
    xs = [1, 2, 3]
    ys = [xs[big(1) : 2], xs[big(1) :], xs[: -big(5)], xs[:: -big(5)], xs[big(5) :: 1]]
    del xs[big(4) : 1]
    xs[big(4) : 1] = [7]
    return f"{ys} {xs} {'abc'[big(1) : 2]} {'abc'[: -big(5)]} {b'abc'[big(1) : 2]!r} {'abc'[2 : 0 : big(5)]}"


def get_item() -> str:
    return str([1, 2][big(1)])


def get_char() -> str:
    return "abc"[-big(1)]


def get_byte() -> str:
    return str(b"abc"[-big(1)])


def set_item() -> str:
    xs = [1, 2]
    xs[big(1)] = 5
    return str(xs)


def del_item() -> str:
    xs = [1, 2]
    del xs[big(1)]
    return str(xs)


def del_past() -> str:
    xs = [1, 2]
    del xs[2]
    return str(xs)


def pop_item() -> str:
    return str([1, 2].pop(big(1)))


def pop_none() -> str:
    xs: list[int] = []
    return str(xs.pop(3))


def repeat_str() -> str:
    return "ab" * -big(1)


def repeat_list() -> str:
    return str([1] * big(1))


def zeros() -> str:
    return str(bytes(-big(1)))


def byte_values() -> str:
    return str(bytes([1, -big(1)]))


def code_point() -> str:
    return chr(-big(1))


def base() -> str:
    return str(int("12", 2**32 + 10))


def tabs() -> str:
    return "a\tb".expandtabs(-big(1))


def rounded() -> str:
    return f"{round(2.5, -big(1))} {round(2.5, big(1))}"


show("as_float", as_float)
show("divided", divided)
show("mixed", mixed)
show("in_list", in_list)
show("as_text", as_text)
show("in_finally", in_finally)
show("slices", slices)
show("get_item", get_item)
show("get_char", get_char)
show("get_byte", get_byte)
show("set_item", set_item)
show("del_item", del_item)
show("del_past", del_past)
show("pop_item", pop_item)
show("pop_none", pop_none)
show("repeat_str", repeat_str)
show("repeat_list", repeat_list)
show("zeros", zeros)
show("byte_values", byte_values)
show("code_point", code_point)
show("base", base)
show("tabs", tabs)
show("rounded", rounded)
