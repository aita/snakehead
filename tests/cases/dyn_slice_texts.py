# snakehead: mode=python
# A slice read, assigned and deleted of a value that takes none: CPython's texts.
class Plain:
    pass


def each(x):
    try:
        print(x[1:2])
    except TypeError as e:
        print("read:", e)
    try:
        x[1:2] = [1]
    except TypeError as e:
        print("store:", e)
    try:
        del x[1:2]
    except TypeError as e:
        print("del:", e)


for v in [5, 1.5, None, "abc", (1, 2), {1}, Plain(), range(3), b"abc", True, frozenset({1})]:
    each(v)
