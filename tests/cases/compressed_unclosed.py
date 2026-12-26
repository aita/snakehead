"""A compressed file open for writing and let go of is finished by the collection that finds it, or at the program's end."""

import bz2
import gc
import gzip
import io
import lzma
import os
import tempfile

d = tempfile.mkdtemp()


def drop(k: int, text: bool) -> None:
    name = os.path.join(d, f"{k}{text}")
    if text:
        t = gzip.open(name, "wt") if k == 0 else bz2.open(name, "wt") if k == 1 else lzma.open(name, "wt")
        t.write("hello\n" * 3)
    elif k == 0:
        with open(name + "x", "wb") as raw:
            g = gzip.GzipFile(fileobj=raw, mode="wb")
            g.write(b"in a file")
            g.close()
        f = gzip.open(name, "wb")
        f.write(b"hello")
    elif k == 1:
        b = bz2.open(name, "wb")
        b.write(b"hello")
    else:
        x = lzma.open(name, "wb")
        x.write(b"hello")


def back(k: int, text: bool) -> bytes:
    name = os.path.join(d, f"{k}{text}")
    return gzip.open(name).read() if k == 0 else bz2.open(name).read() if k == 1 else lzma.open(name).read()


for i in range(3):
    drop(i, False)
    drop(i, True)
gc.collect()
gc.collect()
for i in range(3):
    print(back(i, False), back(i, True))
out = io.BytesIO()
with gzip.GzipFile(fileobj=out, mode="wb", mtime=0) as g:
    g.write(b"abc")
print(gzip.decompress(out.getvalue()))
