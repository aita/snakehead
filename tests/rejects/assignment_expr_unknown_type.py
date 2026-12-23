# error: 3:9: the type of x is unknown: annotate it (x: T | None = None)
def main() -> None:
    if (x := None) is None:
        print(x)
