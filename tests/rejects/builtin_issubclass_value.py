# error: 8:22: issubclass() takes classes (names or type[C] values), not A
class A:
    pass


def main() -> None:
    a = A()
    print(issubclass(a, A))
