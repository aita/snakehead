# error: 7:5: total is claimed @noalloc (line 5), but this makes an int that has no range where T is int, which may be a big int, which allocates
from snakehead.pragma import noalloc


@noalloc
def total[T: (int, float)](xs: list[T], x: T) -> None:
    xs[0] += x


numbers = [1.5]
total(numbers, 2.0)
