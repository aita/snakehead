# snakehead: mode=python
"""str.format() with a field number or an index of too many digits: ValueError, as CPython."""


def f(fmt, *a):
    try:
        print(fmt.format(*a))
    except (ValueError, IndexError) as e:
        print(type(e).__name__, e)


for n in [
    "9223372036854775807",
    "9223372036854775808",
    "99999999999999999999999999",
    "00000000000000000000000000000",
    "00000000000000000001",
    "7",
]:
    f("{" + n + "}", "a", "b")
    f("{" + n + ":>4}", "a", "b")
    f("{0[" + n + "]}", ["x", "y"])
    f("{0:>{" + n + "}}", "a", "b")
