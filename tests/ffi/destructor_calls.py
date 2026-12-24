"""snakehead.ffi: a destructor (ffi.gc) that calls the program, whose exception is reported and goes no further
(tests/ffi_test.py compares with CPython's cffi)."""

from typing import Annotated, TypeAlias

from _tiny_gc_calls import ffi, lib

Res: TypeAlias = Annotated[ffi.CData, "res *"]

closed: list[int] = []
names = {1: "one", 2: "two", 5: "five"}


@ffi.def_extern()
def on_close(id: int) -> None:
    closed.append(id)
    if id in names:
        print("closing", names[id])
        del names[id]
    elif id < 100:
        raise KeyError(id)


def open_one(n: int) -> Res:
    return ffi.gc(lib.res_open(n), lib.res_close_calling)


def lengths(xs: list[int]) -> int:
    """What the destructor changes is seen after it, wherever it is called."""
    total = len(closed)
    p = open_one(1)
    total += len(closed) * 10
    ffi.release(p)
    total += len(closed) * 100
    with open_one(2) as q:
        id: int = q.id
        total += id * 1000 + len(closed) * 10000
    total += len(closed) * 100000 + len(xs)
    return total


def drop(n: int) -> int:
    id: int = open_one(n).id
    return id


def main() -> None:
    print(lengths([1]), closed, names)
    p = open_one(3)
    print("before")
    ffi.release(p)
    print("after", closed)
    try:
        with open_one(4):
            raise ValueError("left the body")
    except ValueError as e:
        print(e, closed)
    q = open_one(5)
    ffi.gc(q, None)
    ffi.release(q)
    print(closed, names)
    closed.clear()
    want = sum([drop(100 + i) for i in range(50)])
    rounds = 0
    spare: list[list[int]] = []
    while len(closed) < 50 and rounds < 200000:
        spare = [[k] for k in range(100)]
        rounds += 1
        lib.log_len()   # (a call of C: where a destructor that calls the program runs)
    print(len(closed), sum(closed) == want, len(spare) % 100)


main()
