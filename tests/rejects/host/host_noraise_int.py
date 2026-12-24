# error: 9:5: f is claimed @noraise (line 7), but this gives n of the host method Mark.__init__ an int that may be past 64 bits, which raises OverflowError
from snakehead.pragma import noraise

from marks import Mark


@noraise
def f(n: int) -> None:
    Mark(n)
