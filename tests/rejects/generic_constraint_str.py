# error: 3:12: % formatting needs a literal format string here
def rem[T: (int, str)](x: T) -> T:
    return x % x
