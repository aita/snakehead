# SPDX-License-Identifier: MIT
"""Common ways to write an assignment expression."""


class P:
    def __init__(self, v: int, nxt: "P | None" = None) -> None:
        self.v = v
        self.nxt = nxt


def mk(k: int) -> P | None:
    return P(k, P(k + 1)) if k > 1 else None


def early(k: int) -> int:
    if (m := mk(k)) is None:
        return 0
    return m.v


def find(d: dict[str, int], k: str) -> int:
    if (v := d.get(k)) is not None:
        return v
    if k in d and (w := d[k]) > 3:
        return w
    return -1


def attr(p: P | None) -> int:
    if p is not None and (n := p.nxt) is not None and (q := n.v) > 2:
        return p.v + n.v + q
    return 0


class Lexer:
    def __init__(self, s: str) -> None:
        self.s = s
        self.i = 0
        self.cur: P | None = None

    def next(self) -> str:
        if self.i >= len(self.s):
            return ""
        self.i += 1
        return self.s[self.i - 1]

    def all(self) -> list[str]:
        out: list[str] = []
        while (c := self.next()) != "":
            if (up := c.upper()) in ("A", "B"):
                continue
            out.append(up)
        return out

    def load(self, k: int) -> int:
        if (cur := self.cur) is None:
            self.cur = cur = P(k)
        return cur.v


def main() -> None:
    print(early(0), early(3))
    print(find({"a": 1, "b": 5}, "b"), find({}, "a"))
    print(attr(None), attr(mk(4)), attr(P(1)))
    print([z.v for x in range(5) if (z := mk(x)) is not None])
    print({x: y for x in range(5) if (y := x * x) % 2 == 0})
    lx = Lexer("abcdab")
    print(lx.all(), lx.load(4), lx.load(5))
    r = g.v if (g := mk(3)) is not None else 0
    print(r)
    total, sq = 0, 0
    for i in range(3):
        total += (sq := i * i) + sq
    print(total, sq if total else 0)
    print(max(xs := [3, 1, 2]), xs, len(s := "abc"), s)
    text = "a,b;c"
    print([p for part in text.split(";") if len(p := part.strip()) > 1])


main()
