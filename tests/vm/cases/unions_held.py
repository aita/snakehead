# SPDX-License-Identifier: MIT
"""Unions of lists, of lists of tuples and of tuples with lists in them, which dynamic code gives values."""


class U:
    def __init__(self, x: "list[int] | str", t: "list[tuple[int, str]] | int", d: "dict[str, str] | int",
                 g: "tuple[list[int], int] | int", n: "list[list[int]] | None", p: "tuple[int, list[tuple[int, float]]] | str") -> None:
        self.x = x
        self.t = t
        self.d = d
        self.g = g
        self.n = n
        self.p = p

    def total(self) -> str:
        return " ".join([str(self.x), str(self.t), str(self.d), str(self.g), str(self.n), str(self.p)])

    def parts(self) -> list[int]:
        out: list[int] = []
        x = self.x
        if isinstance(x, list):
            for a in x:
                out.append(a * 2)
        t = self.t
        if isinstance(t, list):
            for k, s in t:
                out.append(k * 3 + len(s))
            t.append((7, "seven"))
            out.append(t[-1][0] + t[0][0])
        g = self.g
        if isinstance(g, tuple):
            for a in g[0]:
                out.append(a * 5 + g[1])
            g[0].append(11)
        n = self.n
        if n is not None:
            for row in n:
                for a in row:
                    out.append(a * 7)
        p = self.p
        if isinstance(p, tuple):
            for i, f in p[1]:
                out.append(i * 9 + int(f * 10.0) + p[0])
        return out


def show(t: "list[tuple[int, str]] | int", g: "tuple[list[int], int] | int" = 3) -> str:
    return f"{t!r} {g}" + (str(t[0][0] + 1) if isinstance(t, list) else "") + (str(g[0][0] + 1) if isinstance(g, tuple) else "")
