# error: 12:16: total is claimed @noraise (line 9), but this calls lookup, which may raise KeyError (line 6)
from snakehead.pragma import noraise


def lookup(d: dict[str, int], k: str) -> int:
    return d[k]


@noraise
def total(d: dict[str, int]) -> int:
    try:
        return lookup(d, "a")
    except IndexError:   # not the class lookup raises
        return 0
