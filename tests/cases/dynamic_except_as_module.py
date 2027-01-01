# snakehead: mode=python
s = 5


def rd():
    return s


try:
    raise ValueError("v")
except ValueError as s:
    print(repr(s), repr(rd()))
try:
    print(rd())
except NameError as x:
    print(x)
