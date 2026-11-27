# error: 5:20: hasattr() with a computed name of a str is not supported: a computed name is read on an object of a class
"""B3: a computed name on a value that is not an object of a class (CPython answers for
built-in values, whose attributes compiled code does not keep)."""
def f(name: str) -> bool:
    return hasattr("text", name)
