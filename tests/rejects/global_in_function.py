# error: 7:5: global in functions is not supported
from typing import Final

COUNT: Final = 0

def f() -> None:
    global COUNT
