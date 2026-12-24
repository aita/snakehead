"""ffi.from_buffer of one bytearray by several threads, with others that resize it meanwhile
(tests/ffi_test.py compares with CPython's cffi); and ffi.new of a list of a fixed width that
another thread changes, which copies the list as it is at one moment."""

from threading import Event, Thread
from typing import Annotated

from _tiny_pointers import ffi, lib
from snakehead.types import i32

SHARED = bytearray(4 * 256)
READY = Event()


def reader(k: int, out: list[int]) -> None:
    """Lends the buffer again and again, and writes its own items through it."""
    READY.wait()
    for i in range(400):
        p = ffi.from_buffer("uint32_t[]", SHARED)
        p[k] = p[k] + 1
        ffi.release(p)
    out[k] = 1


def resizer(done: list[int]) -> None:
    """Grows and shrinks it again: refused while it is lent."""
    READY.wait()
    for i in range(400):
        try:
            SHARED.append(7)
        except BufferError:
            continue
        while True:
            try:
                SHARED.pop()
                break
            except BufferError:
                pass
    done[0] = 1


NUMBERS: list[i32] = []


def change(done: Event) -> None:
    for k in range(4000):
        NUMBERS.extend([i32(1)] * 64)
        if k % 5 == 4:
            NUMBERS.clear()
    done.set()


def make(done: Event, wrong: list[int]) -> None:
    while not done.is_set():
        p = ffi.new("int[]", NUMBERS)
        q = ffi.new("long long[]", NUMBERS)
        for n, total in ((len(p), sum([p[i] for i in range(len(p))])), (len(q), sum([q[i] for i in range(len(q))]))):
            if n % 64 != 0 or total != n:
                wrong.append(n)


def copies() -> None:
    done = Event()
    wrong: list[int] = []
    ts = [Thread(target=make, args=(done, wrong)) for _ in range(2)] + [Thread(target=change, args=(done,))]
    for t in ts:
        t.start()
    for t in ts:
        t.join()
    print(len(wrong), len(NUMBERS))


def main() -> None:
    out = [0] * 4
    done = [0]
    threads = [Thread(target=reader, args=(k, out)) for k in range(4)]
    threads.append(Thread(target=resizer, args=(done,)))
    for t in threads:
        t.start()
    READY.set()
    for t in threads:
        t.join()
    p = ffi.from_buffer("uint32_t[]", SHARED)
    print(out, done, [p[k] for k in range(4)], len(SHARED), lib.tiny_checksum(ffi.from_buffer("unsigned char[]", SHARED), 16) > 0)
    try:
        SHARED.append(1)
    except BufferError as e:
        print(e)
    # one lent by a thread that has ended is held until it is released
    kept: list[Annotated[ffi.CData, "uint8_t[]"]] = []

    def lend() -> None:
        kept.append(ffi.from_buffer("uint8_t[]", SHARED))

    t = Thread(target=lend)
    t.start()
    t.join()
    ffi.release(p)
    kept[0][0] = 9
    print(SHARED[0])
    copies()


main()
