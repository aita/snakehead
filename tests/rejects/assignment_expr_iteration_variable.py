# error: 3:14: assignment expression cannot rebind comprehension iteration variable 'i' (CPython's SyntaxError)
def main() -> None:
    print([[(i := 1) for j in range(2)] for i in range(3)])
