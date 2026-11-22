# error: 2:10: T appears in no parameter type, so a call could not infer it
def make[T]() -> list[T]:
    return []
