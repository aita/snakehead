# A keyword of two letters right before a quote is no string prefix.
def f(x: bool, s: str) -> str:
    if"a"in s:
        return s
    return"b"if x else"c"


y = 2 if"a"else 3
z = "a"in"abc" or"d"is"d"
