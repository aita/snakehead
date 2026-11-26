# error: 3:12: Format string contains positional fields
def f(d: dict[str, int]) -> str:
    return "{a} {}".format_map(d)
