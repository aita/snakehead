# error: 3:9: `...` is not supported as a value; as the body of a method (an abstract one, a Protocol's) it gives no types, so the method needs its hints (def f(self) -> T: ...)
def f(n: int) -> bool:
    x = ...
    return n > 0
