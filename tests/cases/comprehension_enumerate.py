"""`for t in enumerate(xs)` in a comprehension, one name for the pair: the comprehension's own, not the
function's of that name; enumerate() of several types in one function."""
def f() -> None:
    p = (9, 9)
    ys = [p for p in enumerate([7])]
    print(ys, p)
    q = "q"
    print([str(q) + "!" for q in enumerate(["a"])], q)
    print(list(enumerate(["a"])), list(enumerate([1])), sorted(enumerate("ba"), key=lambda t: t[1]))
    print({p: q for p in enumerate([1, 2]) for q in enumerate(["x"], 3)}, p, q)
    print([[p for p in enumerate(range(k))] for k in enumerate_lens()], p)
    print(max(enumerate([3, 9, 2]), key=lambda t: t[1]), any(p[0] > 1 for p in enumerate("abc")), p)


def enumerate_lens() -> list[int]:
    return [1, 2]


f()
one = 1
print([one for one in enumerate("z")], one)
