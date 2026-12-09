"""The locals the compiler makes itself (Context.Hidden) never meet a program's names.

Each function names a variable as a hidden local was named before (_comp_17_12: its line, column)
beside the construct making it; new_spellings uses today's C++ names. comp_nested is (the
hidden list hid the program's in C++). Host properties' hidden locals need a host class: not here.
"""

from collections.abc import Generator, Iterator
from dataclasses import dataclass


def comp_nested() -> None:
    _comp_17_12: list[int] = [10, 20, 30, 40]
    n = len(_comp_17_12)
    k = 1
    if k > 0:
        r = [_comp_17_12[j] for j in range(n)]
        print(r)


def comp_same_block() -> None:
    _comp_24_8: list[int] = [10, 20, 30, 40]
    n = len(_comp_24_8)
    r = [_comp_24_8[j] for j in range(n)]
    print(r, _comp_24_8)


def comp_variable() -> None:
    # a comprehension's own variable was j_L_C in C++
    j_32_8 = 7
    xs = [1, 2, 3]
    r = [j * j_32_8 for j in xs]
    print(r, j_32_8)


def unpacked_item() -> None:
    # for a, b in a list: unpacked as it is (gen_item's loop makes a hidden item)
    _item37_8 = "mine"
    total = 0
    for a, b in [(1, 2), (3, 4)]:
        total += a * b
    print(total, _item37_8)


def formatted() -> None:
    # "...".format(...) with arguments evaluated first
    _arg0 = "a0"
    _arg1 = "a1"
    _formatted = "f"
    _arg0_52_8 = "c0"
    _formatted_52_8 = "cf"
    s = "{} {}".format(len([1, 2]), str(3) + "x")
    print(s, _arg0, _arg1, _formatted, _arg0_52_8, _formatted_52_8)


def reversed_start(a: int, n: int) -> None:
    # reversed(range(start, ...)): the start read twice
    _start60_22 = -1
    out: list[int] = []
    for i in reversed(range(a + 1, n)):
        out.append(i)
    print(out, _start60_22)


def any_all(xs: list[int]) -> None:
    # any(it) and all(it) over an iterable: the element
    _elt = 99
    print(any(iter(xs)), all(iter(xs)), _elt)


def sort_key(xs: list[str]) -> None:
    # key=len: the parameter of the lambda it stands for
    _key = "k"
    print(sorted(xs, key=len), _key)


@dataclass
class Point:
    x: int
    y: int


def subject_and_parts(p: Point, q: tuple[int, int], d: dict[str, int]) -> None:
    # a match statement's subject, its parts, whether a case matched, a mapping's **rest
    _subject_89_4 = "s"
    _matched_89_4 = "m"
    _subject0_96_4 = "o"
    _value = "v"
    match Point(p.x + 1, p.y):
        case Point(x=1, y=yy) if yy > 0:
            print("first", yy)
        case Point(x=xx, y=0):
            print("second", xx)
        case _:
            print("other")
    match (q[0], q[1]):
        case (0, b):
            print("zero", b)
        case (a, b):
            print("pair", a, b)
    match d:
        case {"a": 1, **rest}:
            print("rest", rest)
        case _:
            print("no a")
    print(_subject_89_4, _matched_89_4, _subject0_96_4, _key_value(), _value)


def _key_value() -> str:
    _key = "k"
    _value = "v"
    _subject0_0_0 = "s0"
    return _key + _value + _subject0_0_0


def new_spellings() -> None:
    # the C++ names hidden locals have (snk_h_) and had (__snk_), as a program's names
    snk_h_comp_120_8, snk_h_v_x_120_8, __snk_comp_120_8, __snk_v_x_120_8 = [1, 2], 5, [3], 6
    xs = [1, 2, 3]
    r = [x + 1 for x in xs]
    print(r, snk_h_comp_120_8, snk_h_v_x_120_8, __snk_comp_120_8, __snk_v_x_120_8)


def two(n: int) -> Iterator[tuple[int, int]]:
    for k in range(n):
        yield (k, k * k)


def gen_item() -> None:
    _item132_8 = "mine"
    total = 0
    for a, b in two(3):
        total += a + b
    print(total, _item132_8)


def inner() -> Generator[int, None, str]:
    yield 1
    return "done"


def outer() -> Generator[int, None, str]:
    result_145_12 = "r"
    print(result_145_12)
    return (yield from inner())


def suspend_result() -> None:
    g = outer()
    print(list(g))


def nested_parts(xs: list[list[int]]) -> None:
    _item_156_14, _matched_155_4 = "o", "m"
    match xs:
        case [[a, b], [c]]:
            print("nested", a, b, c)
        case _:
            print("other")
    print(_item_156_14, _matched_155_4)


def main() -> None:
    comp_nested()
    comp_same_block()
    comp_variable()
    unpacked_item()
    formatted()
    reversed_start(0, 5)
    reversed_start(2, 2)
    any_all([1, 2, 0])
    any_all([])
    sort_key(["ccc", "a", "bb"])
    subject_and_parts(Point(0, 3), (0, 9), {"a": 1, "b": 2})
    subject_and_parts(Point(5, 0), (1, 2), {"b": 2})
    subject_and_parts(Point(5, 5), (1, 2), {"a": 2})
    new_spellings()
    gen_item()
    suspend_result()
    nested_parts([[1, 2], [3]])
    nested_parts([[1], [3]])


if __name__ == "__main__":
    main()
