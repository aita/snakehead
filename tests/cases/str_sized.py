# str methods whose result has a size worked out before it is written, and the lists of split() and
# splitlines(), over texts of one to four bytes a character.


def show(xs: list[str]) -> None:
    print(len(xs), xs)


def one(s: str, t: str, n: int, k: int) -> None:
    show(s.split())
    show(s.split(None, n))
    show(s.rsplit(None, n))
    show(s.splitlines())
    show(s.splitlines(True))
    if t:
        show(s.split(t))
        show(s.split(t, n))
        show(s.rsplit(t, n))
    show([s.replace("", t), s.replace("", t, n), s.replace(t, "é-", n), s.strip(t), s.lstrip(t), s.rstrip(t)])
    show([s.expandtabs(n), s.expandtabs(), s.center(k), s.ljust(k, "é"), s.rjust(k, "😀"), s.zfill(k), s * n, t * k])
    show([s.upper(), s.lower(), s.title(), s.capitalize(), s.swapcase()])
    for step in [-11, -3, -1, 1, 2, 9]:
        part = s[n:k:step]
        whole = s[::step]
        print(repr(part), len(part), repr(whole), len(whole))


def main() -> None:
    pieces = [" ", "\t", "\n", "\r", "\r\n", "\x0b", "\x1c", "\x85", "\u2028", "\u3000", "a", "B", "ab", "é", "â", "漢", "😀", "-", "+", "0", "ß"]
    state = 1223
    for i in range(120):
        s = ""
        t = ""
        for j in range(i % 23):
            state = (state * 1103515245 + 12345) % 2147483648
            s += pieces[state // 65536 % (len(pieces) if i % 3 else 12)]
        for j in range(i % 3):
            state = (state * 1103515245 + 12345) % 2147483648
            t += pieces[state // 65536 % len(pieces)]
        one(s, t, i % 7 - 1, i % 31)


main()
