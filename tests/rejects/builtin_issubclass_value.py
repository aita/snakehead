# error: 8:22: issubclass() takes class names here (a class is not a value in compiled code)
class A:
    pass


def main() -> None:
    a = A()
    print(issubclass(a, A))
