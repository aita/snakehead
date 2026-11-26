# error: 3:12: %(name) conversions mixed with positional ones are not supported
def f(d: dict[str, int]) -> str:
    return "%(a)s %s" % d
