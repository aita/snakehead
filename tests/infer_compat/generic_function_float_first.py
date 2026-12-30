# differs: typed dynamic
# a type parameter given a float, then an int
def last[T](a: T, b: T) -> T: return b
print(last(1.5, 9007199254740993))
