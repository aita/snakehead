# error: 7:17: x is a positional-only parameter: pass it by position
def clamp(x: int, /, lo: int = 0) -> int:
    return max(x, lo)


def main() -> None:
    print(clamp(x=3))
