# SPDX-License-Identifier: MIT
# snakehead: mode=python
import collections.abc
import collections
from collections.abc import Hashable
c = collections.Counter("aab")
print(c["a"])
for x in [], {}, 3, "s", (1,), {1}, iter([]), len, range(3), b"x":
    print(isinstance(x, collections.abc.Sequence), isinstance(x, collections.abc.Mapping), isinstance(x, collections.abc.Iterable),
          isinstance(x, collections.abc.Callable), isinstance(x, collections.abc.Set), isinstance(x, collections.abc.Iterator), isinstance(x, Hashable),
          isinstance(x, collections.abc.Sized), isinstance(x, collections.abc.Container), isinstance(x, collections.abc.MutableMapping), isinstance(x, collections.abc.MutableSequence))
def f(a: collections.abc.Iterable) -> collections.abc.Mapping:
    from collections import abc
    return {k: 1 for k in a}
print(f("ab"))
