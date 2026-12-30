# error: 4:12: expected int, got str
# snakehead: dynamic
def another() -> int:
    return "a str"


print(another())
