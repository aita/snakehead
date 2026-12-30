"""mmap.close() where the program let go of the views, without a release()."""
import mmap


def total(m: mmap.mmap) -> int:
    v = memoryview(m)
    return sum(v) + sum(v[2:5]) + sum(v.cast("I")[1:])


def kept(m: mmap.mmap) -> memoryview:
    return memoryview(m)[4:6]


def shut(what: str, m: mmap.mmap) -> None:
    try:
        m.close()
        print(what, "closed")
    except BufferError as e:
        print(what, e)


def part_of_released(m: mmap.mmap) -> None:
    v = memoryview(m)
    print(v[:4][0])
    v.release()
    shut("a part of a released view", m)


def cast_of_released(m: mmap.mmap) -> None:
    v = memoryview(m)
    v[4:12].cast("I")[1] = 5
    print(v.cast("b")[8])
    v.release()
    shut("casts of a released view", m)


def of_a_view_in_use(m: mmap.mmap) -> None:
    v = memoryview(m)
    print(v[:4][0])
    shut("a part of a view in use", m)
    print(len(v))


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
    part_of_released(mmap.mmap(-1, 64))
    cast_of_released(mmap.mmap(-1, 64))
    of_a_view_in_use(mmap.mmap(-1, 64))


main()
