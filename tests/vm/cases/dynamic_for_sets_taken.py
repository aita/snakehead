# snakehead: mode=python
# A set that typed code takes while a `for` of dynamic code walks it: the walk goes on in its order, or sees its size change
def keep(s: set[int]) -> int:
    s.discard(1000)
    return len(s)


def grow(s: set[int], n: int) -> None:
    s.add(n)


def swap(s: set[int], old: int, new: int) -> None:
    s.discard(old)
    s.add(new)


def walked(s, act, at):
    seen = []
    try:
        for x in s:
            seen.append(x)
            if len(seen) == at:
                if act == "keep":
                    keep(s)
                elif act == "grow":
                    grow(s, 5000)
                elif act == "swap":
                    swap(s, x, x)
    except RuntimeError as e:
        seen.append(str(e))
    return seen, len(s)


def mixed(xs):   # (the names that take both stay without a type)
    return [x for x in xs]


print(mixed(["a", 1]), walked({"a": 1}, "none", 0), walked([1, "b"], "none", 0))
for act in ("keep", "grow", "swap"):
    for at in (1, 3, 7):
        print(act, at, walked({n * 3 for n in range(7)}, act, at))
        print(act, at, walked({5, 1000, 13}, act, at))
        print(act, at, walked(set(), act, at))
s = {4, 9}
keep(s)
print(walked(s, "keep", 1), walked(s, "grow", 1), min(s), s <= {4, 9, 5000}, sorted(s - {4}), sorted(s & {4, 9}))
