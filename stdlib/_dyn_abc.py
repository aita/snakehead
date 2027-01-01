# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""collections.abc for dynamic code: each class is what isinstance() asks of an object, and the methods a class that derives from it
is given (compiler/ocaml/src/syntax/abcs.ml). The methods without a body are the abstract ones. __subclasshook__ says that a class
as an object is asked for what its own type has, and not for its methods."""
from typing import Protocol, runtime_checkable


class _Items:
    def __init__(self, sequence):
        self._snk_sequence = sequence
        self._snk_next = 0

    def __iter__(self):
        return self

    def __next__(self):
        if self._snk_sequence is None:
            raise StopIteration
        try:
            value = self._snk_sequence[self._snk_next]
        except IndexError:
            self._snk_sequence = None
            raise StopIteration from None
        self._snk_next += 1
        return value


@runtime_checkable
class Hashable(Protocol):
    def __subclasshook__(self): ...
    def __hash__(self): ...


@runtime_checkable
class Callable(Protocol):
    def __subclasshook__(self): ...
    def __call__(self, *args, **kwds): ...


@runtime_checkable
class Sized(Protocol):
    def __subclasshook__(self): ...
    def __len__(self): ...


@runtime_checkable
class Container(Protocol):
    def __subclasshook__(self): ...

    def __contains__(self, x):
        return False


@runtime_checkable
class Iterable(Protocol):
    def __subclasshook__(self): ...
    def __iter__(self): ...


@runtime_checkable
class Reversible(Protocol):
    def __subclasshook__(self): ...
    def __iter__(self): ...
    def __reversed__(self): ...


@runtime_checkable
class Collection(Protocol):
    def __subclasshook__(self): ...
    def __len__(self): ...
    def __iter__(self): ...

    def __contains__(self, x):
        return False


@runtime_checkable
class Iterator(Protocol):
    def __subclasshook__(self): ...
    def __next__(self): ...

    def __iter__(self):
        return self


@runtime_checkable
class Generator(Protocol):
    def __subclasshook__(self): ...
    def send(self, value): ...
    def throw(self, typ, val=None, tb=None): ...

    def __iter__(self):
        return self

    def __next__(self):
        return self.send(None)

    def close(self):
        try:
            self.throw(GeneratorExit)
        except (GeneratorExit, StopIteration):
            pass
        else:
            raise RuntimeError("generator ignored GeneratorExit")


@runtime_checkable
class Sequence(Protocol):
    def __subclasshook__(self): ...
    def __len__(self): ...
    def __getitem__(self, index): ...

    def __iter__(self):
        return _Items(self)

    def __contains__(self, value):
        for v in self:
            if v is value or v == value:
                return True
        return False

    def index(self, value, start=0, stop=None):
        if start < 0:
            start = max(len(self) + start, 0)
        if stop is not None and stop < 0:
            stop += len(self)
        i = start
        while stop is None or i < stop:
            try:
                v = self[i]
            except IndexError:
                break
            if v is value or v == value:
                return i
            i += 1
        raise ValueError

    def count(self, value):
        return sum([1 for v in self if v is value or v == value])


@runtime_checkable
class MutableSequence(Protocol):
    def __subclasshook__(self): ...
    def __len__(self): ...
    def __getitem__(self, index): ...
    def __setitem__(self, index, value): ...
    def __delitem__(self, index): ...
    def insert(self, index, value): ...

    def __iter__(self):
        return _Items(self)

    def __contains__(self, value):
        for v in self:
            if v is value or v == value:
                return True
        return False

    def count(self, value):
        return sum([1 for v in self if v is value or v == value])

    def index(self, value, start=0, stop=None):
        if start < 0:
            start = max(len(self) + start, 0)
        if stop is not None and stop < 0:
            stop += len(self)
        i = start
        while stop is None or i < stop:
            try:
                v = self[i]
            except IndexError:
                break
            if v is value or v == value:
                return i
            i += 1
        raise ValueError

    def append(self, value):
        self.insert(len(self), value)

    def clear(self):
        try:
            while True:
                self.pop()
        except IndexError:
            pass

    def reverse(self):
        n = len(self)
        for i in range(n // 2):
            self[i], self[n - i - 1] = self[n - i - 1], self[i]

    def extend(self, values):
        if values is self:
            values = list(values)
        for v in values:
            self.append(v)

    def pop(self, index=-1):
        v = self[index]
        del self[index]
        return v

    def remove(self, value):
        del self[self.index(value)]

    def __iadd__(self, values):
        self.extend(values)
        return self


@runtime_checkable
class Mapping(Protocol):
    def __subclasshook__(self): ...
    def __len__(self): ...
    def __getitem__(self, key): ...
    def __iter__(self): ...

    def get(self, key, default=None):
        try:
            return self[key]
        except KeyError:
            return default

    def __contains__(self, key):
        try:
            self[key]
        except KeyError:
            return False
        else:
            return True

    def keys(self):
        return dict([(k, None) for k in self]).keys()

    def items(self):
        return dict([(k, self[k]) for k in self]).items()

    def values(self):
        return dict([(k, self[k]) for k in self]).values()

    def __eq__(self, other):
        if not isinstance(other, Mapping):
            return NotImplemented
        return dict(self.items()) == dict(other.items())


@runtime_checkable
class MutableMapping(Protocol):
    def __subclasshook__(self): ...
    def __len__(self): ...
    def __getitem__(self, key): ...
    def __setitem__(self, key, value): ...
    def __delitem__(self, key): ...
    def __iter__(self): ...

    def get(self, key, default=None):
        try:
            return self[key]
        except KeyError:
            return default

    def __contains__(self, key):
        try:
            self[key]
        except KeyError:
            return False
        else:
            return True

    def keys(self):
        return dict([(k, None) for k in self]).keys()

    def items(self):
        return dict([(k, self[k]) for k in self]).items()

    def values(self):
        return dict([(k, self[k]) for k in self]).values()

    def __eq__(self, other):
        if not isinstance(other, Mapping):
            return NotImplemented
        return dict(self.items()) == dict(other.items())

    def pop(self, key, *default):
        try:
            value = self[key]
        except KeyError:
            if default:
                return default[0]
            raise
        else:
            del self[key]
            return value

    def popitem(self):
        try:
            key = next(iter(self))
        except StopIteration:
            raise KeyError from None
        value = self[key]
        del self[key]
        return key, value

    def clear(self):
        try:
            while True:
                self.popitem()
        except KeyError:
            pass

    def update(self, other=(), /, **kwds):
        if isinstance(other, Mapping):
            for key in other:
                self[key] = other[key]
        elif hasattr(other, "keys"):
            for key in other.keys():
                self[key] = other[key]
        else:
            for key, value in other:
                self[key] = value
        for key, value in kwds.items():
            self[key] = value

    def setdefault(self, key, default=None):
        try:
            return self[key]
        except KeyError:
            self[key] = default
        return default


@runtime_checkable
class Set(Protocol):
    def __subclasshook__(self): ...
    def __len__(self): ...
    def __iter__(self): ...

    def __contains__(self, value):
        return False

    def __le__(self, other):
        if not isinstance(other, Set):
            return NotImplemented
        if len(self) > len(other):
            return False
        for elem in self:
            if elem not in other:
                return False
        return True

    def __lt__(self, other):
        if not isinstance(other, Set):
            return NotImplemented
        return len(self) < len(other) and self <= other

    def __gt__(self, other):
        if not isinstance(other, Set):
            return NotImplemented
        return len(self) > len(other) and self >= other

    def __ge__(self, other):
        if not isinstance(other, Set):
            return NotImplemented
        if len(self) < len(other):
            return False
        for elem in other:
            if elem not in self:
                return False
        return True

    def __eq__(self, other):
        if not isinstance(other, Set):
            return NotImplemented
        return len(self) == len(other) and self <= other

    def isdisjoint(self, other):
        for value in other:
            if value in self:
                return False
        return True


@runtime_checkable
class MutableSet(Protocol):
    def __subclasshook__(self): ...
    def __len__(self): ...
    def __iter__(self): ...

    def __contains__(self, value):
        return False

    def add(self, value): ...
    def discard(self, value): ...

    def isdisjoint(self, other):
        for value in other:
            if value in self:
                return False
        return True

    def remove(self, value):
        if value not in self:
            raise KeyError(value)
        self.discard(value)

    def pop(self):
        it = iter(self)
        try:
            value = next(it)
        except StopIteration:
            raise KeyError from None
        self.discard(value)
        return value

    def clear(self):
        try:
            while True:
                self.pop()
        except KeyError:
            pass
