# error: 3:24: assignment expression cannot be used in a comprehension iterable expression (CPython's SyntaxError)
def main() -> None:
    print([i for i in (x := [1])], x)
