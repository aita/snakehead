# error: 3:15: format spec "=5": '=' alignment not allowed in string format specifier
def f(s: str) -> str:
    return f"{s:=5}"
