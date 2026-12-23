# error: 9:5: __exit__ returning a int is not supported yet: write -> bool
class Tries:
    def __init__(self) -> None:
        self.left = 3

    def __enter__(self) -> int:
        return self.left

    def __exit__(self, t: object, v: object, tb: object) -> int:
        self.left -= 1
        return self.left


def go(t: Tries) -> int:
    with t:
        return int("a")
    return 0


print(go(Tries()))
