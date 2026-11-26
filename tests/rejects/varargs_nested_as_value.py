# error: 6:9: add has *args or keyword-only parameters: as a value it is not supported yet (call it, or wrap it in a lambda)
def outer() -> int:
    def add(*xs: int) -> int:
        return sum(xs)

    g = add
    return g(1)


def main() -> None:
    print(outer())
