# differs: typed dynamic
# ... a bool, then an int; an error (with TypeVar it is none)
def pick[T](a: T, b: T) -> T: return a
print(pick(True, 2))
print(pick(1, None))
