"""del of items, slices and several targets in a module's top and in a function."""
class C:
    def __init__(self) -> None:
        self.d = {"a": 1, "b": 2}

a: list[int] = [1, 2, 3, 4]
del a[1:]
print(a)
b: list[int] = [1, 2, 3, 4, 5, 6, 7]
del b[0]
del b[::2]
print(b)
del b[-1:], b[0]
print(b)
c = C()
del c.d["a"]
print(c.d)
ba = bytearray(b"abcdef")
del ba[1:3]
print(ba)
try:
    del c.d["zz"]
except KeyError as e:
    print("KeyError", e)
if len(a) == 1:
    del a[0]
print(a)

def main() -> None:
    xs = [1, 2, 3]
    d = {1: 2, 3: 4}
    del (xs[0], d[3]), xs[0]
    print(xs, d)

main()
