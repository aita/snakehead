"""A function that gives a parameter to struct as the format, called and used as a value."""

# snakehead: mode=python
from recs import first

DATA = b"\x01\x02\x03\x04"

# as a value, and with what is not a format
f = first
print(f(DATA, "<h"), list(map(first, [DATA])))


def local(first):
    return first(DATA, "<h")


print(local(lambda d, f: (len(d), f)))
