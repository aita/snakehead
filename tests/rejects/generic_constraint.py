# error: 3:12: only + - * are supported yet on a value of the constrained type parameter T
def half[T: (int, float)](x: T) -> T:
    return x / x
