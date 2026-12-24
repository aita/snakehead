# error: 11:16: show is claimed @noalloc (line 9), but this calls label, which allocates a str (line 6)
from snakehead.pragma import noalloc


def label(n: int) -> str:
    return f"n={n}"


@noalloc
def show(n: int) -> int:
    return len(label(n))
