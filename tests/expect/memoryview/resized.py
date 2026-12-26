# expect: IndexError: index out of bounds on dimension 1
"""A bytearray that a thread makes shorter and longer while others read and write it through views. (CPython refuses the
resize.) The bytes that are there are read, and nothing past them."""
import threading


def main() -> None:
    data = bytearray(b"\7" * 4096)
    v = memoryview(data)
    w = v.cast("Q")
    going = True
    seen: list[set[int]] = [set(), set(), set()]

    def read(at: int) -> None:
        n = 0
        while going:
            try:
                seen[at].add(v[n & 4095])
                seen[at].add(w[n & 511] & 255)
            except IndexError:
                pass
            n += 1

    def write() -> None:
        n = 0
        while going:
            try:
                v[n & 4095] = 7
                w[n & 511] = 0x0707070707070707
                v[8:16] = b"\7" * 8
            except (IndexError, ValueError):
                pass
            n += 1

    threads = [threading.Thread(target=read, args=(0,)), threading.Thread(target=read, args=(1,)), threading.Thread(target=write)]
    for t in threads:
        t.start()
    for _ in range(3000):
        del data[100:]
        data.extend(b"\7" * 100_000)
        del data[4096:]
    going = False
    for t in threads:
        t.join()
    if sorted(seen[0] | seen[1] | {7}) != [7] or len(data) != 4096 or data.count(7) != 4096:
        raise RuntimeError("wrong bytes")
    print(v[4096])


main()
