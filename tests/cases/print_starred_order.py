# print(a, *xs, end=f()): every value, then what the keywords are given, before any text is made; a lone *xs is iterated after the keywords.
def bump(b: list[int]) -> list[int]:
    b[0] += 1
    return b
def end(x: list[int]) -> str:
    x.append(9)
    return "!\n"
b = [0]
print(b, *bump(b))
xs = [1, 2]
print(*xs, end=end(xs))
print("a", *xs, *bump(xs), sep=", ", end=end(xs))
class C:
    def __init__(self, n: int) -> None: self.n = n
    def __str__(self) -> str: return f"C{self.n}"
def inc(c: C) -> list[str]:
    c.n += 1
    return ["z"]
c = C(1)
print(c, *inc(c), c)
print(*range(3), sep="")
t = ("a", "b")
print(*t, end=end(xs), sep="-")
print(*{"k": 1}, *(1, 2), 1.5, None)
print(*"abc", sep=end(xs))
