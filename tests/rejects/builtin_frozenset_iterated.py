# error: 3:14: a set is iterated through sorted(s): its own order is CPython's hash order
def main() -> None:
    for x in frozenset([1, 2]):
        print(x)
