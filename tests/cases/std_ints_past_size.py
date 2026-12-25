"""An int that no C integer holds given to re, itertools and deque: the exceptions of CPython."""

import itertools
import re
from collections import deque


def t(k: int) -> None:
    b = 2**70
    p = re.compile("a")
    try:
        if k == 0:
            print(p.search("aa", b))
        elif k == 1:
            print(p.search("aa", 0, b))
        elif k == 2:
            print(p.match("aa", -b, b))
        elif k == 3:
            print(list(itertools.islice([1], b)))
        elif k == 4:
            print(list(itertools.combinations([1], b)))
        elif k == 5:
            print(list(itertools.batched([1], b)))
        elif k == 6:
            deque([1]).rotate(b)
        elif k == 7:
            print(deque([1])[b])
        elif k == 8:
            print(list(itertools.islice([1], 0, b)))
        elif k == 9:
            print(list(itertools.islice([1], 0, None, b)))
        elif k == 10:
            deque([1])[b] = 2
        elif k == 11:
            deque([1]).insert(b, 1)
        elif k == 12:
            print(list(itertools.permutations([1], b)))
        elif k == 13:
            print(list(itertools.combinations_with_replacement([1], b)))
        elif k == 14:
            print(deque([1], b))
        elif k == 15:
            print(list(itertools.repeat(1, b)))
        elif k == 16:
            print([1][b])
        elif k == 17:
            print(p.findall("aa", b), p.fullmatch("a", b))
        else:
            print(list(p.finditer("aa", b)))
    except Exception as e:
        print(type(e).__name__, e)


for i in range(19):
    if i != 15:
        print(i, end=" ")
        t(i)
