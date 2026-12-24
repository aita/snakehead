# error: 8:16: size is claimed @noalloc (line 6), but this allocates a str
from snakehead.pragma import noalloc


# an f-string of a T allocates whatever T is
@noalloc
def size[T: (int, float)](a: T) -> int:
    return len(f"{a}")


print(size(1))
