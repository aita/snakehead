"""Threads that write and read the parts of one bytearray through views."""
import threading


def fill(v: memoryview, k: int) -> None:
    for r in range(3):
        for i in range(len(v)):
            v[i] = (i * k + r) & 255


def total(v: memoryview, out: list[int], at: int) -> None:
    t = 0
    for x in v:
        t += x
    out[at] = t + sum(v[1:-1])


def main() -> None:
    n = 2000
    data = bytearray(4 * n)
    whole = memoryview(data)
    parts = [whole[k * n : (k + 1) * n] for k in range(4)]
    threads = [threading.Thread(target=fill, args=(parts[k], k + 1)) for k in range(4)]
    for t in threads:
        t.start()
    for t in threads:
        t.join()
    out = [0] * 4
    threads = [threading.Thread(target=total, args=(parts[k], out, k)) for k in range(4)]
    for t in threads:
        t.start()
    for t in threads:
        t.join()
    want = [bytes((i * (k + 1) + 2) & 255 for i in range(n)) for k in range(4)]
    print([parts[k] == want[k] for k in range(4)], out, len(data), data == b"".join(want))


main()
