"""ffi.from_buffer of a bytearray that only other objects hold: its bytes stay where C has them, and its count of loans with
them, while the collector works (gc = "generational" moves what no variable refers to)."""

from _tiny_pointers import ffi


class Box:
    def __init__(self, n: int) -> None:
        self.raw = bytearray(n)


class Shelf:
    def __init__(self, n: int) -> None:
        self.box = Box(n)


def waste(k: int) -> int:
    total = 0
    for i in range(k):
        total += len([str(i), str(i + 1)][0])
    return total


def main() -> None:
    kept: list[Shelf] = []
    wrong = 0
    for n in range(1, 100):
        shelf = Shelf(n)
        lent = ffi.from_buffer("unsigned char[]", shelf.box.raw)
        for i in range(n):
            lent[i] = (i * 7 + n) % 251
            waste(3)
        for i in range(n):
            if shelf.box.raw[i] != (i * 7 + n) % 251:
                wrong += 1
        ffi.release(lent)
        shelf.box.raw.append(1)   # (a BufferError while it is lent)
        kept.append(shelf)
    print(wrong, len(kept), len(kept[50].box.raw))


main()
