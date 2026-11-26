# error: 3:12: == on float | int is not supported yet: only unions of int, str, bool, None and plain Enums compare as CPython does
def same(a: int | float, b: int) -> bool:
    return a == b
