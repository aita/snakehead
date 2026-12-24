"""A slice's bounds and step past 64 bits are clamped, as CPython does; an index past them is its IndexError."""


def main() -> None:
    big = 1 << 70
    xs = [1, 2, 3, 4, 5]
    s = "héllo"
    a = "hello"
    b = b"hello"
    print(xs[big:], xs[:big], xs[-big:], xs[:-big], xs[-big:big])
    print(s[big:], s[:big], s[-big:], s[:-big], a[-big:big], a[big:])
    print(b[big:], b[:big], b[-big:], b[:-big])
    ba = bytearray(b)
    print(ba[big:], ba[:big], ba[-big:], ba[:-big])
    print(xs[::big], xs[::-big], s[::big], s[::-big], b[::big], ba[::-big])
    del xs[big:]
    xs[big:] = [6]
    xs[-big:0] = [0]
    print(xs)


def more() -> None:
    big = 1 << 70
    xs = [1, 2, 3]
    ba = bytearray(b"abc")
    top = (1 << 63) - 1
    print(xs[2::top], xs[0::-top], xs[2::big], "abc"[1::big], ba[2::top])
    ba[1::big] = b"z"
    xs[1::big] = [9]
    print(xs, ba)
    del xs[0::big]
    del ba[0::-big]
    print(xs, ba)
    for k in range(10):
        try:
            if k == 0:
                xs.insert(big, 1)
            elif k == 1:
                xs.pop(big)
            elif k == 2:
                xs[big] = 1
            elif k == 3:
                print(xs[-big])
            elif k == 4:
                ba.insert(big, 1)
            elif k == 5:
                ba.pop(-big)
            elif k == 6:
                ba[big] = 1
            elif k == 7:
                print(ba[big])
            elif k == 8:
                del xs[big]
            else:
                del ba[big]
        except (OverflowError, IndexError) as e:
            print(k, type(e).__name__, e)
        xs.append(k)
        ba.append(k)
    print(xs, ba)


def index(k: int) -> None:
    big = 1 << 70
    xs = [1, 2, 3]
    s = "abc"
    u = "héé"
    b = b"abc"
    ba = bytearray(b"abc")
    t = (1, 2, 3)
    vt: tuple[int, ...] = (1, 2, 3)
    ns = [big, -big]
    for i in ns:
        try:
            if k == 0:
                print(xs[i])
            elif k == 1:
                xs[i] = 1
            elif k == 2:
                del xs[i]
            elif k == 3:
                print(s[i])
            elif k == 4:
                print(u[i])
            elif k == 5:
                print(b[i])
            elif k == 6:
                print(ba[i])
            elif k == 7:
                ba[i] = 1
            elif k == 8:
                del ba[i]
            elif k == 9:
                print(vt[i])
            elif k == 10:
                xs[i] += 1
            elif k == 11:
                print(-1)
            elif k == 12:
                xs.pop(i)
            elif k == 13:
                xs.insert(i, 1)
            elif k == 14:
                ba.pop(i)
            elif k == 15:
                ba.insert(i, 1)
            elif k == 16:
                ba[i] += 1
            elif k == 17:
                print(s[i] == "a")
            else:
                print(len(t))
        except (IndexError, OverflowError) as e:
            print(k, type(e).__name__, e)


if __name__ == "__main__":
    main()
    more()
    for k in range(19):
        index(k)
