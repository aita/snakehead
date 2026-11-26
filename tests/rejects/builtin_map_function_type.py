# error: 7:20: map() needs a function of int here (this is Callable[[str], int])
def length(s: str) -> int:
    return len(s)


def main() -> None:
    print(list(map(length, [1, 2])))
