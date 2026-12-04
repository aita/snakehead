# error: 7:5: global COUNT: COUNT is a Final constant, which cannot be assigned
from typing import Final

COUNT: Final = 0

def f() -> None:
    global COUNT
