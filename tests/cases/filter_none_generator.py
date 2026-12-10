"""filter(None, gen(...)): a generator call as filter's source (it was a C++ error). Both element types."""
from typing import Iterator

def gen(n: int) -> Iterator[int]:
    for i in range(n):
        yield i

def sgen(n: int) -> Iterator[str]:
    for i in range(n):
        yield "" if i == 1 else str(i)

print(list(filter(None, [0, 1, 2])))
print(list(filter(None, gen(3))))
print(list(filter(None, sgen(3))))
print(list(map(abs, gen(3))))
print(list(filter(lambda v: v > 0, gen(3))))
