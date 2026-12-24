# error: 13:11: f is claimed @noraise (line 11), but this makes the text of a D, which may hold an int of any size
from snakehead.pragma import noraise
from dataclasses import dataclass


@dataclass
class D:
    n: int


@noraise
def f(d: D) -> None:
    print(d)


f(D(1))
