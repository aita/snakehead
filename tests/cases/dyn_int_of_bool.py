# snakehead: mode=python
# int(a), +a and round(a) of an a narrowed to int that holds a bool: the int, as in CPython.
def f(a):
    if isinstance(a, int):
        return [int(a), +a, round(a), a]
    return None


def g(a):
    if isinstance(a, int):
        a = int(a)
        return str(a) + f"{a}"
    return "no"


print(f(True), f(False), f(3), int(True), f(10**30), f("x"))
print(g(True), g(False), g(7), g(2.0))
