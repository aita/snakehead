# error: 6:5: d is a parameter of Mapping[K, V], which is only read here: take a list or a dict to change it
from collections.abc import Mapping


def put(d: Mapping[str, int]) -> None:
    d["a"] = 1


put({})
