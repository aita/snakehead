"""A union of an int and a float (a bool and a float, bytes and a bytearray): 2 == 2.0 across its members, in a
list's `in`, index(), count() and remove(), and in ==."""
xs: list[int | float | str] = [1, 2.0, "3", 4]
two: int | float | str = 2
tf: int | float | str = 2.0
print(2 in xs, 1.0 in xs, "3" in xs, two in xs, tf in xs, 2 not in xs, 5 in xs)
print(xs.count(2), xs.count(1.0), xs.count(two), xs.count(tf))
print(two == tf, two == 2.0, tf == 2, two != tf, tf == "2", two == 2)
ys: list[int | float | str] = [1.0, 2, "3", 4.0]
print(xs == ys, xs != ys, xs[:2] == ys[:2], (two, 1) == (tf, 1), [two] == [tf])


def where(v: int | float | str) -> int:
    try:
        return xs.index(v)
    except ValueError:
        return -1


print(where(2), where(1.0), where(4), where("3"), where(4.0), where(9))
zs = list(xs)
try:
    zs.remove(2)
    zs.remove(1.0)
except ValueError as e:
    print(e)
print(zs)
o: int | float | None = 2
p: int | float | None = 2.0
print(o == p, [o] == [p])
big: int | float = 2**53 + 1
fl: int | float = 2.0**53
print(big == fl, [big].count(fl), [fl].count(big))
nan = float("nan")
ns: list[int | float | str] = [nan, 1]
print(ns.count(1.0))
