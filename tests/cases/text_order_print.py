# SPDX-License-Identifier: MIT
# The texts that print() shows are made in order: a container's, a union's, a class's __str__ or __repr__
class A:
    def __init__(self, n: str) -> None:
        self.n = n

    def __repr__(self) -> str:
        log.append(self.n)
        global g
        g = A(self.n + "'")
        return f"A{self.n}"


class H:
    def __init__(self) -> None:
        self.u: A | int = A("u")
        self.k: list[A] = [A("k")]
        self.o: A | None = A("o")


log: list[str] = []
g = A("g")
h = H()
print(h.k, h.u, g, h.o, len(log))
print(g, h.u, sep="-", end="!\n")
print([g], g, h.k[0], sep="".join([str(g), "+"]))
print(log)
xs: list[A | int] = [g, 1, g]
print(xs, g)
print(f"{h.k} {h.u} {g} {h.o} {len(log)}")
