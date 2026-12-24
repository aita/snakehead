# error: 3:22: assignment expression within a comprehension cannot be used in a class body (CPython's SyntaxError)
class C:
    a: list[int] = [(x := i) for i in range(3)]
