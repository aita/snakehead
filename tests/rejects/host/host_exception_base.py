# error: 10:21: expected ValueError, got Gone
"""A host exception class of a hand-written stub derives from the built-in base it names: a Gone
is a Missing and a LookupError (the first lines check), not a ValueError."""
from handmade_exc import Gone, Missing


def main(g: Gone) -> None:
    m: Missing = g
    e: LookupError = m
    v: ValueError = g
    print(e, v)
