# error: 9:11: the types of the arguments in xs of g are not inferred: add a hint to it
def g(n, *xs):
    return n


def main() -> None:
    rest = [2, 3]
    print(g(1, 2))
    print(g(1, *rest))


main()
