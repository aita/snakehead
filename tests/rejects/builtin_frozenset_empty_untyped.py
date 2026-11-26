# error: 3:9: an empty frozenset needs a type: annotate the variable (s: frozenset[int] = frozenset())
def main() -> None:
    s = frozenset()
    print(len(s))
