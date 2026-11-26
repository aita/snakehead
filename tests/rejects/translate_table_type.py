# error: 3:24: str.translate() takes a dict[int, ...] of int, str or None values here, not a dict[str, str]
def f(s: str, table: dict[str, str]) -> str:
    return s.translate(table)
