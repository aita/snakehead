"""An offset (a captured one, a global one) that another thread changes between the test of a word's bytes and their read."""
import struct
import threading

at_top = 0


def main() -> None:
    b = bytes(range(16))
    o = 0
    going = True

    def change() -> None:
        nonlocal o
        while going:
            o = 0
            o = 1 << 45

    def change_top() -> None:
        global at_top
        while going:
            at_top = 0
            at_top = 1 << 45

    threads = [threading.Thread(target=change), threading.Thread(target=change_top)]
    for t in threads:
        t.start()
    seen: set[int] = set()
    for _ in range(200_000):
        seen.add(int.from_bytes(b[o : o + 4], "little"))
        seen.add(int.from_bytes(b[at_top : at_top + 4], "little"))
        try:
            seen.add(struct.unpack_from("<I", b, o)[0])
            seen.add(struct.unpack_from("<I", b, at_top)[0])
        except struct.error:
            pass
    going = False
    for t in threads:
        t.join()
    # (all of b: the slice reads the offset twice)
    whole = int.from_bytes(b, "little")
    print([x for x in sorted(seen) if x not in (0, 0x03020100) and x != whole])


main()
