# differs: typed dynamic
# ... an int, then a float: an error
def pick[T](a: T, b: T) -> T: return a
print(pick(1.5, 2), pick(2, 1.5))
