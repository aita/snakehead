"""An operation on a shared container that ends in an error leaves it usable: its lock is let go."""

from threading import Thread

LIST: list[int] = [1, 2, 3]
BYTES = bytearray(b"abc")


def refuse(k: int) -> None:
    big = 1 << (70 + k % 2)
    if k == 0:
        LIST.insert(big, 1)
    elif k == 1:
        LIST.pop(big)
    elif k == 2:
        LIST[big] = 1
    elif k == 3:
        print(LIST[-big])
    elif k == 4:
        del LIST[big]
    elif k == 5:
        print(LIST[:: big - big])
    elif k == 6:
        BYTES.insert(big, 1)
    elif k == 7:
        BYTES.pop(-big)
    elif k == 8:
        BYTES[big] = 1
    elif k == 9:
        print(BYTES[big])
    elif k == 10:
        del BYTES[big]
    elif k == 11:
        LIST.pop(100)
    elif k == 12:
        BYTES[0] = 300
    elif k == 13:
        LIST[::2] = [1]
    else:
        LIST.remove(1000)


def work(out: list[str]) -> None:
    big = 1 << 80
    for k in range(15):
        try:
            refuse(k)
            out.append(f"{k} went on")
        except (OverflowError, IndexError, ValueError):
            out.append(f"{k} refused")
        LIST.append(k)
        BYTES.append(k)
        if len(LIST[big:]) != 0 or len(BYTES[-big:]) == 0:
            out.append("a slice")


def main() -> None:
    outs: list[list[str]] = [[] for _ in range(3)]
    ts = [Thread(target=work, args=(out,)) for out in outs]
    for t in ts:
        t.start()
    for t in ts:
        t.join()
    print(outs[0])
    print(
        " ".join(outs[0]) == " ".join(outs[1]) == " ".join(outs[2]),
        len(LIST),
        len(BYTES),
    )


if __name__ == "__main__":
    main()
