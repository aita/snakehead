# error: 3:12: == on float | int is not supported yet: a member's values cannot be compared as CPython does, or equal those of another
def same(a: int | float, b: int) -> bool:
    return a == b
