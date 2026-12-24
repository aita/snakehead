# error: 9:5: f is claimed @noraise (line 7), but this calls the host method Mark.__init__, which may raise OverflowError
from snakehead import noraise

from marks import Mark


@noraise
def f(n: int) -> None:
    Mark(n)
