# A `T | None` narrowed back to T on the VM, where T is itself an X | None of a reference: None, or the X as it is.
class C:
    def __init__(self, n: int) -> None:
        self.n = n


def f[T](a: T, x: T | None) -> T:
    t = a
    if x is not None:
        t = x
    return t


def shown(c: C | None) -> str:
    return "none" if c is None else f"C{c.n}"


c: C | None = C(3)
n: C | None = None
print(shown(f(n, c)), shown(f(c, n)))
xs: list[int] | None = [1]
no: list[int] | None = None
ys = f(no, xs)
print(ys is not None and xs is not None and ys is xs, f(xs, no) == xs)
s: str | None = "s"
ns: str | None = None
print(f(ns, s), f(s, ns))
t: tuple[int, str] | None = (1, "a")
nt: tuple[int, str] | None = None
print(f(nt, t), f(t, nt), f(nt, nt))
d: dict[str, int] | None = {"a": 1}
nd: dict[str, int] | None = None
print(f(nd, d), f(d, nd))
