# error: 11:9: joined is claimed @noalloc (line 9), but this calls add, which allocates a str where T is str (line 6)
from snakehead.pragma import noalloc


def add[T: (int, str)](a: T, b: T) -> T:
    return a + b


@noalloc
def joined(a: str, b: str) -> int:
    c = add(a, b)
    return len(c)


print(joined("a", "b"))
