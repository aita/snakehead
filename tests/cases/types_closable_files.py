"""snakehead.types.Closable and Seekable of files on the disk."""
import os
import tempfile

from snakehead.types import Closable, Seekable


def shut(xs: list[Closable]) -> None:
    for x in xs:
        x.close()


def size(f: Seekable) -> int:
    f.seek(0, 2)
    return f.tell()


p = os.path.join(tempfile.mkdtemp(), "f")
w = open(p, "w")
w.write("hello")
shut([w])
r = open(p, "rb")
t = open(p)
print(size(r), size(t))
shut([r, t])
print(r.closed, t.closed)
print(Closable.__name__)
