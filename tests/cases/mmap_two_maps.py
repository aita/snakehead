"""Two maps of one file are the same memory, and read() sees it too (not on WebAssembly, where each is a copy)."""
import mmap
import os
import tempfile


def main() -> None:
    with tempfile.TemporaryDirectory() as d:
        path = os.path.join(d, "x")
        with open(path, "wb") as out:
            out.write(b"hello\nworld\nabc")
        with open(path, "r+b") as f:
            a = mmap.mmap(f.fileno(), 0)
            b = mmap.mmap(f.fileno(), 0, access=mmap.ACCESS_READ)
            c = mmap.mmap(f.fileno(), 0, access=mmap.ACCESS_COPY)
            a[0] = 90
            print(a[0], b[0], c[0])
            c[0] = 1
            print(a[0], b[0], c[0])
            with memoryview(b) as v, memoryview(a) as w:
                w[1:3] = b"--"
                print(v[1], b[:], v == w)
            for m in (a, b, c):
                m.close()


main()
