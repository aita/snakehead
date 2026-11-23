# expect: fatal: a finalizer allocates
"""A host object whose finalizer allocates: the collection that finalizes it stops the program
(debug builds check what a finalizer does)."""
from greedy import Greedy


def drop() -> None:
    g = Greedy()
    print("made one")
    keep = [g]
    print(len(keep))
