# error: 3:12: % formatting needs a literal format string here
def f(fmt: str, n: int) -> str:
    return fmt % n
