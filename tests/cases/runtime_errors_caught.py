"""The errors of the runtime's own operations, each caught where it is: an int past 64 bits as a count, a
place or a width, a slice's step of 0, a byte out of range, the text of an int past 4300 digits."""


def rep(s: str, n: int) -> str:
    return s * n


def grow(xs: list[int], n: int) -> list[int]:
    xs *= n
    return xs


def saug(s: str, n: int) -> str:
    try:
        s *= n
    except OverflowError as e:
        print("s", s, e)
    return s


def half(n: int) -> float:
    return n * 0.5


def main() -> None:
    big = 10**400
    xs = [1, 2, 3]
    b = bytearray(b"abc")
    for k in range(40):
        try:
            match k:
                case 0:
                    print(rep("ab", big))
                case 1:
                    print(grow(xs, big))
                case 2:
                    print(saug("a", big))
                case 3:
                    print(half(big))
                case 4:
                    xs.insert(big, 1)
                case 5:
                    xs.pop(big)
                case 6:
                    print("a".center(big))
                case 7:
                    print("a".zfill(big))
                case 8:
                    print("a b".split(" ", big))
                case 9:
                    print("a".replace("a", "b", big))
                case 10:
                    print(xs[::0])
                case 11:
                    print("abc"[::0])
                case 12:
                    print(b"abc"[::0])
                case 13:
                    del xs[big]
                case 14:
                    b.insert(big, 1)
                case 15:
                    b.insert(0, 256)
                case 16:
                    b.pop(big)
                case 17:
                    b.append(300)
                case 18:
                    print(bytes(big))
                case 19:
                    print(bytearray(-1))
                case 20:
                    print(b"ab" * big)
                case 21:
                    b *= big
                case 22:
                    print(chr(big))
                case 23:
                    print(f"{big:.2f}")
                case 24:
                    print(str(big**20))
                case 25:
                    print([big**20])
                case 26:
                    print(f"{big**20}")
                case 27:
                    print("%*d" % (big, 3))
                case 28:
                    print("a".expandtabs(big))
                case 29:
                    print(big / 3)
                case 30:
                    print(300 in b)
                case 31:
                    print(b.find(300))
                case 32:
                    print(1.5 < big, big == 1.0)
                case 33:
                    print("x".ljust(3, "ab"))
                case 34:
                    print([1] * big)
                case 35:
                    print("a".partition(""))
                case 36:
                    print(b"a".split(b""))
                case 37:
                    xs[::2] = [1]
                case 38:
                    print({1: 2}.popitem())
                case _:
                    print(ord("ab"))
        except Exception as e:
            print(k, type(e).__name__, e)
    print(xs, b)


main()
