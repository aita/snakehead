# error: 7:12: joined is claimed @noalloc (line 5), but this allocates a str
from snakehead.pragma import noalloc


@noalloc
def joined[T: str](a: T, b: T) -> str:
    return a + b


print(joined("a", "b"))
