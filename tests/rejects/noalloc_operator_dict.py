# error: 7:12: merge is claimed @noalloc (line 5), but this allocates a dict
from snakehead.pragma import noalloc


@noalloc
def merge(a: dict[str, int], b: dict[str, int]) -> dict[str, int]:
    return a | b


print(merge({}, {}))
