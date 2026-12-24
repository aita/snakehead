# error: 7:12: repeated is claimed @noalloc (line 5), but this allocates a bytearray
from snakehead.pragma import noalloc


@noalloc
def repeated(a: bytearray, n: int) -> bytearray:
    return a * n


print(repeated(bytearray(), 1))
