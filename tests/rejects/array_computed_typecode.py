# error: 7:18: array.array() takes a constant typecode here

from array import array


def make(code: str) -> array[int]:
    return array(code, [1, 2])


print(make("I"))
