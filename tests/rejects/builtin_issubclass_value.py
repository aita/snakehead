# error: 8:22: issubclass() takes class names, or a type[BaseException] value (not A)
class A:
    pass


def main() -> None:
    a = A()
    print(issubclass(a, A))
