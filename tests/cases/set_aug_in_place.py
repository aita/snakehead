s: set[int] = {1, 2, 3}
a = s
s |= {3, 4}
s &= {1, 3, 4}
s ^= {9}
s -= {1}
print(sorted(s), sorted(a))

t: set[str] = {"a", "b"}
u = t
t |= {"c"}
t &= {"a", "c", "z"}
t ^= {"c", "q"}
t -= {"a"}
print(sorted(t), sorted(u))

# self operands
v: set[int] = {1, 2}
w = v
v |= v
print(sorted(v))
v &= v
print(sorted(v))
v ^= v
print(sorted(v), sorted(w))
x: set[int] = {5, 6}
x -= x
print(sorted(x))

# in a field / list element
class C:
    def __init__(self) -> None:
        self.s: set[int] = {1}
c = C()
al = c.s
c.s |= {2}
print(sorted(al))
ls: list[set[int]] = [{1}, {2}]
ls[0] |= {7}
print(sorted(ls[0]))

# frozenset: new object, alias unchanged
f: frozenset[int] = frozenset({1, 2})
g = f
f |= frozenset({3})
print(sorted(f), sorted(g))
f &= frozenset({1, 3})
f ^= frozenset({3, 8})
f -= frozenset({1})
print(sorted(f), sorted(g))

# list += *=
l: list[int] = [1]
m = l
l += [2, 3]
l *= 2
print(l, m)
l += l
print(l)
sl: list[str] = ["x"]
sl += ["y"]
sl *= 2
print(sl)

# bool and int still fine
b = True
b &= False
n = 12
n |= 3
n &= 14
n ^= 5
print(b, n)


def local(items: list[int]) -> None:
    s: set[int] = {0}
    alias = s
    for i in items:
        s |= {i, i + 1}
    s -= {2}
    s ^= {0, 1}
    s &= {0, 3, 4}
    print(sorted(s), sorted(alias))
    fs: frozenset[str] = frozenset({"a"})
    keep = fs
    fs |= frozenset({"b"})
    print(sorted(fs), sorted(keep))
    t: set[str] = {"p", "q"}
    u = t
    t -= {"p"}
    print(sorted(u))


local([1, 2, 3])


# the value rebinds the target: CPython reads it first, updates that object, stores it back
class Box:
    def __init__(self) -> None:
        self.s: set[int] = {1}
        self.items: list[int] = [1]
        self.d: dict[str, int] = {"a": 1}


box = Box()


def rebind_set(box: Box) -> set[int]:
    box.s = {100}
    return {2}


def rebind_list(box: Box) -> list[int]:
    box.items = [100]
    return [2]


def rebind_dict(box: Box) -> dict[str, int]:
    box.d = {"z": 100}
    return {"b": 2}


old_s = box.s
box.s |= rebind_set(box)
print(sorted(box.s), sorted(old_s))
old_items = box.items
box.items += rebind_list(box)
print(box.items, old_items)
old_items = box.items
box.items *= len(rebind_list(box))
print(box.items, old_items)
old_d = box.d
box.d |= rebind_dict(box)
print(sorted(box.d.items()), sorted(old_d.items()))

# list and dict targets in a subscript, with an alias
rows: list[list[int]] = [[1], [2]]
row0 = rows[0]
rows[0] += [9]
rows[1] *= 2
print(rows, row0)
dd: dict[str, set[int]] = {"k": {1}}
ks = dd["k"]
dd["k"] |= {2}
dd["k"] -= {1}
print(sorted(ks), sorted(dd["k"]))

# dict | and |=: a copy, and in place; the receiver's keys keep their place
base: dict[str, int] = {"a": 1, "b": 2}
alias = base
merged = base | {"b": 20, "c": 3}
print(list(merged.items()), list(base.items()))
base |= {"b": 21, "d": 4}
print(list(alias.items()))
base |= base
print(list(alias.items()))
nested: dict[int, list[int]] = {1: [1]}
other = nested | {2: [2]}
other[1].append(5)
print(nested, other)

# an intersection that changes the set, a symmetric difference and a difference with itself
big: set[int] = {0, 1, 2, 3, 4, 5, 6, 7, 8, 9}
view = big
big &= {0, 3, 6, 9, 12}
print(sorted(view))
big ^= big
print(sorted(view), len(big))
