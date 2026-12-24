# error: 8:16: f is claimed @noraise (line 6), but this makes the text of an int of any size, which raises ValueError past 4300 digits
from snakehead.pragma import noraise
from dataclasses import dataclass


@noraise
def f(n: int) -> str:
    return str(n)


print(f(1))
