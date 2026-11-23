# error: 3:12: operators on a value of a type parameter are not supported
def add[T](a: T, b: T) -> T:
    return a + b
