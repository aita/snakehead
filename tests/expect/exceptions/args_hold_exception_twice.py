# expect: ValueError: [1, ValueError([...]), ValueError([...]), X('a')]
# snakehead: dynamic
class X(Exception):
    def __str__(self):
        return "X!"


xs = [1]
try:
    raise ValueError(xs)
except ValueError as b:
    xs.append(b)
    xs.append(b)
    xs.append(X("a"))
    raise
