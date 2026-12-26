# SPDX-License-Identifier: MIT
# An f-string makes the text of each value before it evaluates the next: a later __str__ or call may change the value.
class Box:
    def __init__(self) -> None:
        self.n = 1

    def __str__(self) -> str:
        return f"Box{self.n}"


xs: list[str] = ["a"]
fs: list[float] = [1.5]
bs: list[bool] = [True]
ns: list[int] = [1]
ls: list[list[int]] = [[1]]
ba = bytearray(b"x")
d: dict[str, int] = {"a": 1}
s: set[int] = {1}
t: tuple[list[int], int] = (ns, 1)
box = Box()
opt: list[str] | None = xs


class Pop:
    def __str__(self) -> str:
        xs.append("b")
        fs.append(2.5)
        bs.append(False)
        ns.append(2)
        ls[0].append(7)
        ba.append(65)
        d["b"] = 2
        s.add(2)
        box.n += 1
        return "p"


print(f"{xs} {Pop()}")
print(f"{fs} {Pop()}")
print(f"{bs} {Pop()}")
print(f"{ns} {Pop()}")
print(f"{ls} {Pop()}")
print(f"{ba} {Pop()}")
print(f"{d} {Pop()}")
print(f"{sorted(s)} {s} {Pop()}")
print(f"{t} {Pop()}")
print(f"{box} {Pop()} {box}")
print(f"{opt} {len(xs)} {Pop()} {len(xs)}")
print(f"{xs!r:>40} {Pop()!s:>3} {xs}")


def grow() -> int:
    xs.append("c")
    return 3


xs = ["a"]
print(f"{xs} {grow()}")
print(f"{xs} {grow() + 1:>4} {xs}")
print(f"{xs} {grow() / 2:.2f} {xs}")
