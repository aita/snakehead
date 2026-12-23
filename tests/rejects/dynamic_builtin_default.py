# error: 5:12: the built-in float as a default value is not supported yet
# snakehead: dynamic
"""A built-in as a default value: a lambda, which nothing would compile."""

def f(kind=float):
    return kind(3)


print(f())
