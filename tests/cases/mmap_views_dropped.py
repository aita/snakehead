"""mmap.close() where the program let go of the views, without a release()."""
import mmap


def total(m: mmap.mmap) -> int:
    v = memoryview(m)
    return sum(v) + sum(v[2:5]) + sum(v.cast("I")[1:])


def kept(m: mmap.mmap) -> memoryview:
    return memoryview(m)[4:6]


def main() -> None:
    m = mmap.mmap(-1, 64)
    m[:4] = b"abcd"
    print(total(m), total(m))
    views = [kept(m), kept(m)]
    for _ in range(3):
        try:
            m.close()
            print("closed", m.closed)
        except BufferError as e:
            print(e, m.closed, len(views))
            views.pop()


main()
