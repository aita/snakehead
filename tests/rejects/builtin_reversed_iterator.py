# error: 4:16: reversed() of an iterator: it has no end to start from (CPython: TypeError)
def main() -> None:
    it = iter([1, 2])
    print(list(reversed(it)))
