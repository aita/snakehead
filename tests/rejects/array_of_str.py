# error: 6:15: array[str] is not supported: an array holds ints (array[int]) or floats (array[float])

from array import array


def first(xs: array[str]) -> str:
    return xs[0]


print(first)
