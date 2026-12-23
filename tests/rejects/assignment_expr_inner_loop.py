# error: 3:48: comprehension inner loop cannot rebind assignment expression target 'j' (CPython's SyntaxError)
def main() -> None:
    print([j for i in range(3) if (j := i) for j in range(2)])
