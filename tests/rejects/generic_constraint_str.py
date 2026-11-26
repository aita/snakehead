# error: 3:12: / // % on a value of the constrained type parameter T are supported only where its types are int and float
def rem[T: (int, str)](x: T) -> T:
    return x % x
