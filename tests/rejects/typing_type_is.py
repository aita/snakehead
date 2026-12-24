# error: 2:20: from typing import TypeIs is not supported yet: write the isinstance() test where its answer is used
from typing import TypeIs

def is_int(x: int | str) -> TypeIs[int]:
    return isinstance(x, int)

def f(x: int | str) -> int:
    if is_int(x):
        return x + 1
    return len(x)

print(f(1), f('ab'))
