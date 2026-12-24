# error: 7:12: joined is claimed @noalloc (line 5), but this allocates a bytes
from snakehead.pragma import noalloc


@noalloc
def joined(a: bytes, b: bytes) -> bytes:
    return a + b


print(joined(b"", b""))
