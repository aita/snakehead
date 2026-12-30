"""Threads that write the parts of one mapping through views, and a mapping closed under others' reads."""
import mmap
import threading


def fill(v: memoryview, k: int) -> None:
    for i in range(len(v)):
        v[i] = (i * k) & 255


def read(m: mmap.mmap, out: list[str], at: int) -> None:
    n = 0
    try:
        while True:
            if m[n % 64 : n % 64 + 4] != bytes(4) or m.find(b"\0") != 0:
                out[at] = "wrong"
                return
            n += 1
    except ValueError as e:
        out[at] = str(e)


def written(m: mmap.mmap, n: int) -> None:
    whole = memoryview(m)
    threads = [threading.Thread(target=fill, args=(whole[k * n : (k + 1) * n], k + 1)) for k in range(4)]
    for t in threads:
        t.start()
    for t in threads:
        t.join()
    print([whole[k * n : (k + 1) * n] == bytes((i * (k + 1)) & 255 for i in range(n)) for k in range(4)])


def main() -> None:
    m = mmap.mmap(-1, 20_000)
    written(m, 5000)
    m.close()   # (the threads' views are gone with them)
    print(m.closed)
    for _ in range(3):
        z = mmap.mmap(-1, 4096)
        out = ["", "", ""]
        readers = [threading.Thread(target=read, args=(z, out, k)) for k in range(3)]
        for r in readers:
            r.start()
        z.close()
        for r in readers:
            r.join()
        print(out, z.closed)


main()
