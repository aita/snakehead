# error: 3:5: a tuple has no method append (it cannot be changed)
def f(*xs: int) -> int:
    xs.append(1)
    return len(xs)


def main() -> None:
    print(f(1))
