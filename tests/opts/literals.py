# A list, a set or a dict of constants looked into where it is written: not made (docs/design/hir-opt.md, literals)
def f(k: int, w: str, x: float) -> bool:
    a = k in {1, 2} or w not in ["a", "b"]
    b = {"a": 1, "b": 2}[w] + {"a": 1}.get(w, k)
    c = {1: "x"}.get(k)
    d = x in {1.5, 2.5}
    e = {"a": k}[w]  # a value that is no constant
    g = {"a": 1, "a": 2}[w]  # a key written twice
    h = w in {w, "a"}  # an element that is no constant
    i = {1: (1, 2)}[k]  # a value that is a tuple
    s = {1, 2}  # a set with a name
    return a and b > 0 and c is None and d and e > g and h and i == (1, 2) and k in s


print(f(1, "a", 1.5))
