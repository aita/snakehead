# error: 3:12: str.translate() with 1 argument(s) is not supported yet
def f(s: str, table: dict[int, str]) -> str:
    return s.translate(table)
