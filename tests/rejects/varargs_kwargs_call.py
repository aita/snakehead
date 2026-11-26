# error: 8:13: ** arguments are not supported
def f(a: int, b: int) -> int:
    return a + b


def main() -> None:
    d = {"a": 1, "b": 2}
    print(f(**d))
