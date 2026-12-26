# error: 3:1: f can reach its end without returning a int
# snakehead: dynamic, pedantic
def f(n) -> int:
    if n > 1:
        return n


print(f(1))
