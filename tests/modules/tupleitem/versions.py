def parts(n: int) -> tuple[int, int, int]:
    return n // 10000, n // 100 % 100, n % 100


VERSION: tuple[int, int, int] = parts(10506)
PAIR: tuple[int, str] = (len(str(VERSION[0])), "x")
