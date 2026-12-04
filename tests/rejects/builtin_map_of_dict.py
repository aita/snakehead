# error: 8:28: a dict through iter(), map(), filter() or zip() is not supported yet: loop over it with for
def double(x: int) -> int:
    return 2 * x


def main() -> None:
    d = {1: 2}
    print(list(map(double, d)))
