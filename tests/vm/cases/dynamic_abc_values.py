# SPDX-License-Identifier: MIT
# snakehead: mode=python
from collections.abc import Sequence, Mapping, MutableMapping, MutableSequence, Set, Sized, Container, Collection, Reversible, Iterable, Callable, Generator
print(isinstance([1], Sequence), isinstance([1], MutableSequence), isinstance((1,), MutableSequence))
for x in [], {}, 3, "s", (1,), {1}, iter([]), len, range(3), b"x", {}.keys():
    print([isinstance(x, c) for c in (Sequence, Mapping, MutableMapping, MutableSequence, Set, Sized, Container, Collection, Reversible, Iterable, Callable)])
class U:
    def __len__(self): return 1
print(isinstance(U(), Sized), isinstance(U(), Iterable))
from collections.abc import Iterator, Hashable, Generator
def gen(): yield 1
class A:
    def __iter__(self): return iter([])
for x in [], {}, 3, "s", (1,), {1}, iter([]), len, range(3), b"x", {}.keys(), gen(), A(), A, 2.5, None:
    print(isinstance(x, Sequence), isinstance(x, Mapping))
    print(isinstance(x, Iterable), isinstance(x, Callable), isinstance(x, Iterator), isinstance(x, Hashable))
