# error: 6:16: a slice of a memoryview with a step is not supported (CPython gives a view of every k-th item)


def every(b: bytes) -> memoryview:
    v = memoryview(b)
    return v[::2]


print(len(every(b"abc")))
