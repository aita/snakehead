# error: 3:7: the items of this list are of several types (int, str): annotate the variable (xs: list[A | B] = ...)
xs = ["a"]
print([1, *xs])
