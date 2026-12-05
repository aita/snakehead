# error: 3:12: str.format_map() with 1 argument(s) is not supported yet
def f(s: str) -> str:
    return s.format_map({"a": 1})
