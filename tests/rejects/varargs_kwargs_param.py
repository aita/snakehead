# error: 2:17: **opts is not supported: name the keyword parameters (after * they can only be passed by keyword)
def f(a: int, **opts: int) -> int:
    return a


def main() -> None:
    print(f(1))
