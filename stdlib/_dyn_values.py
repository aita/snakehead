# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""The base of a class below int, float, str, bytes or tuple in dynamic code (Dynamic.builtin_bases): `class C(int)` derives from
IntObject, whose _value_ is the int. What the built-in type does is done with that, and gives a plain value, as CPython's own methods
do of an object of such a class. isinstance(x, int) is True of one, which the runtime knows by these bases (built_in_above), and
where an int is expected it takes the object's own (enum_prim). _snk_start() is the type's __new__: it gives the object its value,
once, of the class's arguments.
"""
from typing import Any

from _dyn_slice import slice


def _plain(v):
    """The value that an object of one of these classes is, another one as it is"""
    return v._value_ if isinstance(v, ValueObject) else v


def _number(v) -> bool:
    return isinstance(v, (int, float))


class ValueObject:
    def __repr__(self):
        return repr(self._value_)

    def __hash__(self):
        return hash(self._value_)

    def __copy__(self):
        raise TypeError(f"copy.copy() of a {type(self).__name__!r}, a class below a built-in type, is not supported in dynamic code yet")

    def __deepcopy__(self, memo):
        raise TypeError(f"copy.deepcopy() of a {type(self).__name__!r}, a class below a built-in type, is not supported in dynamic code yet")


class IntObject(ValueObject):
    def __init__(self, /, *args, **kwds):
        # (assigned on every path: a field of the object, not one that is looked for by its name)
        self._value_: Any = self._value_ if hasattr(self, "_value_") else int(*args, **kwds)

    def _snk_start(self, /, *args, **kwds):
        self._value_ = self._value_ if hasattr(self, "_value_") else int(*args, **kwds)

    def __eq__(self, other):
        return self._value_ == _plain(other) if _number(other) else NotImplemented

    def __ne__(self, other):
        return self._value_ != _plain(other) if _number(other) else NotImplemented

    def __lt__(self, other):
        return self._value_ < _plain(other) if _number(other) else NotImplemented

    def __le__(self, other):
        return self._value_ <= _plain(other) if _number(other) else NotImplemented

    def __gt__(self, other):
        return self._value_ > _plain(other) if _number(other) else NotImplemented

    def __ge__(self, other):
        return self._value_ >= _plain(other) if _number(other) else NotImplemented

    def __hash__(self):
        return hash(self._value_)

    def __add__(self, other):
        return self._value_ + _plain(other) if _number(other) else NotImplemented

    def __radd__(self, other):
        return _plain(other) + self._value_ if _number(other) else NotImplemented

    def __sub__(self, other):
        return self._value_ - _plain(other) if _number(other) else NotImplemented

    def __rsub__(self, other):
        return _plain(other) - self._value_ if _number(other) else NotImplemented

    def __truediv__(self, other):
        return self._value_ / _plain(other) if _number(other) else NotImplemented

    def __rtruediv__(self, other):
        return _plain(other) / self._value_ if _number(other) else NotImplemented

    def __floordiv__(self, other):
        return self._value_ // _plain(other) if _number(other) else NotImplemented

    def __rfloordiv__(self, other):
        return _plain(other) // self._value_ if _number(other) else NotImplemented

    def __mod__(self, other):
        return self._value_ % _plain(other) if _number(other) else NotImplemented

    def __rmod__(self, other):
        return _plain(other) % self._value_ if _number(other) else NotImplemented

    def __mul__(self, other):
        return self._value_ * _plain(other) if _number(other) or isinstance(other, (str, bytes, list, tuple, bytearray)) else NotImplemented

    def __rmul__(self, other):
        return _plain(other) * self._value_ if _number(other) or isinstance(other, (str, bytes, list, tuple, bytearray)) else NotImplemented

    def __lshift__(self, other):
        return self._value_ << _plain(other) if isinstance(other, int) else NotImplemented

    def __rlshift__(self, other):
        return _plain(other) << self._value_ if isinstance(other, int) else NotImplemented

    def __rshift__(self, other):
        return self._value_ >> _plain(other) if isinstance(other, int) else NotImplemented

    def __rrshift__(self, other):
        return _plain(other) >> self._value_ if isinstance(other, int) else NotImplemented

    def __and__(self, other):
        return self._value_ & _plain(other) if isinstance(other, int) else NotImplemented

    def __rand__(self, other):
        return _plain(other) & self._value_ if isinstance(other, int) else NotImplemented

    def __or__(self, other):
        return self._value_ | _plain(other) if isinstance(other, int) else NotImplemented

    def __ror__(self, other):
        return _plain(other) | self._value_ if isinstance(other, int) else NotImplemented

    def __xor__(self, other):
        return self._value_ ^ _plain(other) if isinstance(other, int) else NotImplemented

    def __rxor__(self, other):
        return _plain(other) ^ self._value_ if isinstance(other, int) else NotImplemented

    def __pow__(self, other, mod=None):
        if not _number(other):
            return NotImplemented
        return self._value_ ** _plain(other) if mod is None else pow(self._value_, _plain(other), _plain(mod))

    def __rpow__(self, other, mod=None):
        return _plain(other) ** self._value_ if _number(other) else NotImplemented

    def __divmod__(self, other):
        return divmod(self._value_, _plain(other)) if _number(other) else NotImplemented

    def __rdivmod__(self, other):
        return divmod(_plain(other), self._value_) if _number(other) else NotImplemented

    def __round__(self, /, *args):
        return round(self._value_, *args)

    def __int__(self):
        return self._value_

    def __index__(self):
        return self._value_

    def __float__(self):
        return float(self._value_)

    def __bool__(self):
        return self._value_ != 0

    def __neg__(self):
        return -self._value_

    def __pos__(self):
        return self._value_

    def __invert__(self):
        return ~self._value_

    def __abs__(self):
        return abs(self._value_)

    def __trunc__(self):
        return self._value_

    def __floor__(self):
        return self._value_

    def __ceil__(self):
        return self._value_

    def __format__(self, spec):
        return format(self._value_, spec) if spec else str(self)

    @property
    def real(self):
        return self._value_

    @property
    def imag(self):
        return 0

    @property
    def numerator(self):
        return self._value_

    @property
    def denominator(self):
        return 1

    @classmethod
    def from_bytes(cls, /, *args, **kwds):
        return cls(int.from_bytes(*args, **kwds))

    def conjugate(self, /, *args, **kwds):
        return self._value_.conjugate(*args, **kwds)

    def is_integer(self, /, *args, **kwds):
        return self._value_.is_integer(*args, **kwds)

    def as_integer_ratio(self, /, *args, **kwds):
        return self._value_.as_integer_ratio(*args, **kwds)

    def bit_length(self, /, *args, **kwds):
        return self._value_.bit_length(*args, **kwds)

    def bit_count(self, /, *args, **kwds):
        return self._value_.bit_count(*args, **kwds)

    def to_bytes(self, /, *args, **kwds):
        return self._value_.to_bytes(*args, **kwds)


class FloatObject(ValueObject):
    def __init__(self, /, *args, **kwds):
        # (assigned on every path: a field of the object, not one that is looked for by its name)
        self._value_: Any = self._value_ if hasattr(self, "_value_") else float(*args)

    def _snk_start(self, /, *args, **kwds):
        self._value_ = self._value_ if hasattr(self, "_value_") else float(*args)

    def __eq__(self, other):
        return self._value_ == _plain(other) if _number(other) else NotImplemented

    def __ne__(self, other):
        return self._value_ != _plain(other) if _number(other) else NotImplemented

    def __lt__(self, other):
        return self._value_ < _plain(other) if _number(other) else NotImplemented

    def __le__(self, other):
        return self._value_ <= _plain(other) if _number(other) else NotImplemented

    def __gt__(self, other):
        return self._value_ > _plain(other) if _number(other) else NotImplemented

    def __ge__(self, other):
        return self._value_ >= _plain(other) if _number(other) else NotImplemented

    def __hash__(self):
        return hash(self._value_)

    def __add__(self, other):
        return self._value_ + _plain(other) if _number(other) else NotImplemented

    def __radd__(self, other):
        return _plain(other) + self._value_ if _number(other) else NotImplemented

    def __sub__(self, other):
        return self._value_ - _plain(other) if _number(other) else NotImplemented

    def __rsub__(self, other):
        return _plain(other) - self._value_ if _number(other) else NotImplemented

    def __mul__(self, other):
        return self._value_ * _plain(other) if _number(other) else NotImplemented

    def __rmul__(self, other):
        return _plain(other) * self._value_ if _number(other) else NotImplemented

    def __truediv__(self, other):
        return self._value_ / _plain(other) if _number(other) else NotImplemented

    def __rtruediv__(self, other):
        return _plain(other) / self._value_ if _number(other) else NotImplemented

    def __floordiv__(self, other):
        return self._value_ // _plain(other) if _number(other) else NotImplemented

    def __rfloordiv__(self, other):
        return _plain(other) // self._value_ if _number(other) else NotImplemented

    def __mod__(self, other):
        return self._value_ % _plain(other) if _number(other) else NotImplemented

    def __rmod__(self, other):
        return _plain(other) % self._value_ if _number(other) else NotImplemented

    def __pow__(self, other, mod=None):
        if not _number(other):
            return NotImplemented
        return self._value_ ** _plain(other) if mod is None else pow(self._value_, _plain(other), _plain(mod))

    def __rpow__(self, other, mod=None):
        return _plain(other) ** self._value_ if _number(other) else NotImplemented

    def __divmod__(self, other):
        return divmod(self._value_, _plain(other)) if _number(other) else NotImplemented

    def __rdivmod__(self, other):
        return divmod(_plain(other), self._value_) if _number(other) else NotImplemented

    def __round__(self, /, *args):
        return round(self._value_, *args)

    def __float__(self):
        return self._value_

    def __int__(self):
        return int(self._value_)

    def __bool__(self):
        return self._value_ != 0.0

    def __neg__(self):
        return -self._value_

    def __pos__(self):
        return self._value_

    def __abs__(self):
        return abs(self._value_)

    def __trunc__(self):
        return int(self._value_)

    def __floor__(self):
        return int(self._value_ // 1)

    def __ceil__(self):
        return -int(-self._value_ // 1)

    def __format__(self, spec):
        return format(self._value_, spec) if spec else str(self)

    @property
    def real(self):
        return self._value_

    @property
    def imag(self):
        return 0.0

    @classmethod
    def fromhex(cls, text, /):
        return cls(float.fromhex(text))

    def conjugate(self, /, *args, **kwds):
        return self._value_.conjugate(*args, **kwds)

    def is_integer(self, /, *args, **kwds):
        return self._value_.is_integer(*args, **kwds)

    def as_integer_ratio(self, /, *args, **kwds):
        return self._value_.as_integer_ratio(*args, **kwds)

    def hex(self, /, *args, **kwds):
        return self._value_.hex(*args, **kwds)


class StrObject(ValueObject):
    def __init__(self, /, *args, **kwds):
        # (assigned on every path: a field of the object, not one that is looked for by its name)
        self._value_: Any = self._value_ if hasattr(self, "_value_") else str(*args, **kwds)

    def _snk_start(self, /, *args, **kwds):
        self._value_ = self._value_ if hasattr(self, "_value_") else str(*args, **kwds)

    def __eq__(self, other):
        return self._value_ == _plain(other) if isinstance(other, str) else NotImplemented

    def __ne__(self, other):
        return self._value_ != _plain(other) if isinstance(other, str) else NotImplemented

    def __lt__(self, other):
        return self._value_ < _plain(other) if isinstance(other, str) else NotImplemented

    def __le__(self, other):
        return self._value_ <= _plain(other) if isinstance(other, str) else NotImplemented

    def __gt__(self, other):
        return self._value_ > _plain(other) if isinstance(other, str) else NotImplemented

    def __ge__(self, other):
        return self._value_ >= _plain(other) if isinstance(other, str) else NotImplemented

    def __hash__(self):
        return hash(self._value_)

    def __str__(self):
        return self._value_

    def __format__(self, spec):
        return format(self._value_, spec) if spec else str(self)

    def __add__(self, other):
        if not isinstance(other, str):
            raise TypeError(f'can only concatenate str (not "{type(other).__name__}") to str')
        return self._value_ + _plain(other)

    def __radd__(self, other):
        return _plain(other) + self._value_ if isinstance(other, str) else NotImplemented

    def __mod__(self, args):
        return self._value_ % args

    def __rmod__(self, other):
        return _plain(other) % self._value_ if isinstance(other, str) else NotImplemented

    @staticmethod
    def maketrans(*args):
        return str.maketrans(*args)

    def join(self, items, /):
        return self._value_.join(items)

    def split(self, sep=None, maxsplit=-1):
        return self._value_.split(_plain(sep), maxsplit)

    def rsplit(self, sep=None, maxsplit=-1):
        return self._value_.rsplit(_plain(sep), maxsplit)

    def translate(self, table, /):
        return self._value_.translate(table)

    def format(self, /, *args, **kwds):
        return self._value_.format(*args, **kwds)

    def format_map(self, mapping, /):
        return self._value_.format_map(mapping)

    def __len__(self):
        return len(self._value_)

    def __iter__(self):
        return iter(self._value_)

    def __contains__(self, value):
        return _plain(value) in self._value_

    def __getitem__(self, key):
        if isinstance(key, slice):
            return self._value_[key.start:key.stop:key.step]
        return self._value_[key]

    def __mul__(self, n):
        return self._value_ * _plain(n)

    def __rmul__(self, n):
        return _plain(n) * self._value_

    def capitalize(self, /, *args, **kwds):
        return self._value_.capitalize(*[_plain(a) for a in args], **kwds)

    def casefold(self, /, *args, **kwds):
        return self._value_.casefold(*[_plain(a) for a in args], **kwds)

    def center(self, /, *args, **kwds):
        return self._value_.center(*[_plain(a) for a in args], **kwds)

    def count(self, /, *args, **kwds):
        return self._value_.count(*[_plain(a) for a in args], **kwds)

    def encode(self, /, *args, **kwds):
        return self._value_.encode(*[_plain(a) for a in args], **kwds)

    def endswith(self, /, *args, **kwds):
        return self._value_.endswith(*[_plain(a) for a in args], **kwds)

    def expandtabs(self, /, *args, **kwds):
        return self._value_.expandtabs(*[_plain(a) for a in args], **kwds)

    def find(self, /, *args, **kwds):
        return self._value_.find(*[_plain(a) for a in args], **kwds)

    def index(self, /, *args, **kwds):
        return self._value_.index(*[_plain(a) for a in args], **kwds)

    def isalnum(self, /, *args, **kwds):
        return self._value_.isalnum(*[_plain(a) for a in args], **kwds)

    def isalpha(self, /, *args, **kwds):
        return self._value_.isalpha(*[_plain(a) for a in args], **kwds)

    def isascii(self, /, *args, **kwds):
        return self._value_.isascii(*[_plain(a) for a in args], **kwds)

    def isdecimal(self, /, *args, **kwds):
        return self._value_.isdecimal(*[_plain(a) for a in args], **kwds)

    def isdigit(self, /, *args, **kwds):
        return self._value_.isdigit(*[_plain(a) for a in args], **kwds)

    def isidentifier(self, /, *args, **kwds):
        return self._value_.isidentifier(*[_plain(a) for a in args], **kwds)

    def islower(self, /, *args, **kwds):
        return self._value_.islower(*[_plain(a) for a in args], **kwds)

    def isnumeric(self, /, *args, **kwds):
        return self._value_.isnumeric(*[_plain(a) for a in args], **kwds)

    def isprintable(self, /, *args, **kwds):
        return self._value_.isprintable(*[_plain(a) for a in args], **kwds)

    def isspace(self, /, *args, **kwds):
        return self._value_.isspace(*[_plain(a) for a in args], **kwds)

    def istitle(self, /, *args, **kwds):
        return self._value_.istitle(*[_plain(a) for a in args], **kwds)

    def isupper(self, /, *args, **kwds):
        return self._value_.isupper(*[_plain(a) for a in args], **kwds)

    def ljust(self, /, *args, **kwds):
        return self._value_.ljust(*[_plain(a) for a in args], **kwds)

    def lower(self, /, *args, **kwds):
        return self._value_.lower(*[_plain(a) for a in args], **kwds)

    def lstrip(self, /, *args, **kwds):
        return self._value_.lstrip(*[_plain(a) for a in args], **kwds)

    def partition(self, /, *args, **kwds):
        return self._value_.partition(*[_plain(a) for a in args], **kwds)

    def removeprefix(self, /, *args, **kwds):
        return self._value_.removeprefix(*[_plain(a) for a in args], **kwds)

    def removesuffix(self, /, *args, **kwds):
        return self._value_.removesuffix(*[_plain(a) for a in args], **kwds)

    def replace(self, /, *args, **kwds):
        return self._value_.replace(*[_plain(a) for a in args], **kwds)

    def rfind(self, /, *args, **kwds):
        return self._value_.rfind(*[_plain(a) for a in args], **kwds)

    def rindex(self, /, *args, **kwds):
        return self._value_.rindex(*[_plain(a) for a in args], **kwds)

    def rjust(self, /, *args, **kwds):
        return self._value_.rjust(*[_plain(a) for a in args], **kwds)

    def rpartition(self, /, *args, **kwds):
        return self._value_.rpartition(*[_plain(a) for a in args], **kwds)

    def rstrip(self, /, *args, **kwds):
        return self._value_.rstrip(*[_plain(a) for a in args], **kwds)

    def splitlines(self, /, *args, **kwds):
        return self._value_.splitlines(*[_plain(a) for a in args], **kwds)

    def startswith(self, /, *args, **kwds):
        return self._value_.startswith(*[_plain(a) for a in args], **kwds)

    def strip(self, /, *args, **kwds):
        return self._value_.strip(*[_plain(a) for a in args], **kwds)

    def swapcase(self, /, *args, **kwds):
        return self._value_.swapcase(*[_plain(a) for a in args], **kwds)

    def title(self, /, *args, **kwds):
        return self._value_.title(*[_plain(a) for a in args], **kwds)

    def upper(self, /, *args, **kwds):
        return self._value_.upper(*[_plain(a) for a in args], **kwds)

    def zfill(self, /, *args, **kwds):
        return self._value_.zfill(*[_plain(a) for a in args], **kwds)


class BytesObject(ValueObject):
    def __init__(self, /, *args, **kwds):
        # (assigned on every path: a field of the object, not one that is looked for by its name)
        self._value_: Any = self._value_ if hasattr(self, "_value_") else bytes(*args, **kwds)

    def _snk_start(self, /, *args, **kwds):
        self._value_ = self._value_ if hasattr(self, "_value_") else bytes(*args, **kwds)

    def __eq__(self, other):
        return self._value_ == _plain(other) if isinstance(other, (bytes, bytearray)) else NotImplemented

    def __ne__(self, other):
        return self._value_ != _plain(other) if isinstance(other, (bytes, bytearray)) else NotImplemented

    def __lt__(self, other):
        return self._value_ < _plain(other) if isinstance(other, (bytes, bytearray)) else NotImplemented

    def __le__(self, other):
        return self._value_ <= _plain(other) if isinstance(other, (bytes, bytearray)) else NotImplemented

    def __gt__(self, other):
        return self._value_ > _plain(other) if isinstance(other, (bytes, bytearray)) else NotImplemented

    def __ge__(self, other):
        return self._value_ >= _plain(other) if isinstance(other, (bytes, bytearray)) else NotImplemented

    def __hash__(self):
        return hash(self._value_)

    def __bytes__(self):
        return self._value_

    def __add__(self, other):
        if not isinstance(other, (bytes, bytearray)):
            raise TypeError(f"can't concat {type(other).__name__} to {type(self).__name__}")
        return self._value_ + _plain(other)

    def __radd__(self, other):
        return _plain(other) + self._value_ if isinstance(other, (bytes, bytearray)) else NotImplemented

    def __mod__(self, args):
        return self._value_ % args

    @staticmethod
    def maketrans(a, b, /):
        return bytes.maketrans(a, b)

    @classmethod
    def fromhex(cls, text, /):
        return cls(bytes.fromhex(text))

    def join(self, items, /):
        return self._value_.join([_plain(x) for x in items])

    def __len__(self):
        return len(self._value_)

    def __iter__(self):
        return iter(self._value_)

    def __contains__(self, value):
        return _plain(value) in self._value_

    def __getitem__(self, key):
        if isinstance(key, slice):
            return self._value_[key.start:key.stop:key.step]
        return self._value_[key]

    def __mul__(self, n):
        return self._value_ * _plain(n)

    def __rmul__(self, n):
        return _plain(n) * self._value_

    def capitalize(self, /, *args, **kwds):
        return self._value_.capitalize(*[_plain(a) for a in args], **kwds)

    def center(self, /, *args, **kwds):
        return self._value_.center(*[_plain(a) for a in args], **kwds)

    def count(self, /, *args, **kwds):
        return self._value_.count(*[_plain(a) for a in args], **kwds)

    def decode(self, /, *args, **kwds):
        return self._value_.decode(*[_plain(a) for a in args], **kwds)

    def endswith(self, /, *args, **kwds):
        return self._value_.endswith(*[_plain(a) for a in args], **kwds)

    def expandtabs(self, /, *args, **kwds):
        return self._value_.expandtabs(*[_plain(a) for a in args], **kwds)

    def find(self, /, *args, **kwds):
        return self._value_.find(*[_plain(a) for a in args], **kwds)

    def hex(self, /, *args, **kwds):
        return self._value_.hex(*[_plain(a) for a in args], **kwds)

    def index(self, /, *args, **kwds):
        return self._value_.index(*[_plain(a) for a in args], **kwds)

    def isalnum(self, /, *args, **kwds):
        return self._value_.isalnum(*[_plain(a) for a in args], **kwds)

    def isalpha(self, /, *args, **kwds):
        return self._value_.isalpha(*[_plain(a) for a in args], **kwds)

    def isascii(self, /, *args, **kwds):
        return self._value_.isascii(*[_plain(a) for a in args], **kwds)

    def isdigit(self, /, *args, **kwds):
        return self._value_.isdigit(*[_plain(a) for a in args], **kwds)

    def islower(self, /, *args, **kwds):
        return self._value_.islower(*[_plain(a) for a in args], **kwds)

    def isspace(self, /, *args, **kwds):
        return self._value_.isspace(*[_plain(a) for a in args], **kwds)

    def istitle(self, /, *args, **kwds):
        return self._value_.istitle(*[_plain(a) for a in args], **kwds)

    def isupper(self, /, *args, **kwds):
        return self._value_.isupper(*[_plain(a) for a in args], **kwds)

    def ljust(self, /, *args, **kwds):
        return self._value_.ljust(*[_plain(a) for a in args], **kwds)

    def lower(self, /, *args, **kwds):
        return self._value_.lower(*[_plain(a) for a in args], **kwds)

    def lstrip(self, /, *args, **kwds):
        return self._value_.lstrip(*[_plain(a) for a in args], **kwds)

    def partition(self, /, *args, **kwds):
        return self._value_.partition(*[_plain(a) for a in args], **kwds)

    def removeprefix(self, /, *args, **kwds):
        return self._value_.removeprefix(*[_plain(a) for a in args], **kwds)

    def removesuffix(self, /, *args, **kwds):
        return self._value_.removesuffix(*[_plain(a) for a in args], **kwds)

    def replace(self, /, *args, **kwds):
        return self._value_.replace(*[_plain(a) for a in args], **kwds)

    def rfind(self, /, *args, **kwds):
        return self._value_.rfind(*[_plain(a) for a in args], **kwds)

    def rindex(self, /, *args, **kwds):
        return self._value_.rindex(*[_plain(a) for a in args], **kwds)

    def rjust(self, /, *args, **kwds):
        return self._value_.rjust(*[_plain(a) for a in args], **kwds)

    def rpartition(self, /, *args, **kwds):
        return self._value_.rpartition(*[_plain(a) for a in args], **kwds)

    def rsplit(self, /, *args, **kwds):
        return self._value_.rsplit(*[_plain(a) for a in args], **kwds)

    def rstrip(self, /, *args, **kwds):
        return self._value_.rstrip(*[_plain(a) for a in args], **kwds)

    def split(self, /, *args, **kwds):
        return self._value_.split(*[_plain(a) for a in args], **kwds)

    def splitlines(self, /, *args, **kwds):
        return self._value_.splitlines(*[_plain(a) for a in args], **kwds)

    def startswith(self, /, *args, **kwds):
        return self._value_.startswith(*[_plain(a) for a in args], **kwds)

    def strip(self, /, *args, **kwds):
        return self._value_.strip(*[_plain(a) for a in args], **kwds)

    def swapcase(self, /, *args, **kwds):
        return self._value_.swapcase(*[_plain(a) for a in args], **kwds)

    def title(self, /, *args, **kwds):
        return self._value_.title(*[_plain(a) for a in args], **kwds)

    def translate(self, /, *args, **kwds):
        return self._value_.translate(*[_plain(a) for a in args], **kwds)

    def upper(self, /, *args, **kwds):
        return self._value_.upper(*[_plain(a) for a in args], **kwds)

    def zfill(self, /, *args, **kwds):
        return self._value_.zfill(*[_plain(a) for a in args], **kwds)


class TupleObject(ValueObject):
    def __init__(self, /, *args, **kwds):
        # (assigned on every path: a field of the object, not one that is looked for by its name)
        self._value_: Any = self._value_ if hasattr(self, "_value_") else tuple(*args)

    def _snk_start(self, /, *args, **kwds):
        self._value_ = self._value_ if hasattr(self, "_value_") else tuple(*args)

    def __eq__(self, other):
        return self._value_ == _plain(other) if isinstance(other, tuple) else NotImplemented

    def __ne__(self, other):
        return self._value_ != _plain(other) if isinstance(other, tuple) else NotImplemented

    def __lt__(self, other):
        return self._value_ < _plain(other) if isinstance(other, tuple) else NotImplemented

    def __le__(self, other):
        return self._value_ <= _plain(other) if isinstance(other, tuple) else NotImplemented

    def __gt__(self, other):
        return self._value_ > _plain(other) if isinstance(other, tuple) else NotImplemented

    def __ge__(self, other):
        return self._value_ >= _plain(other) if isinstance(other, tuple) else NotImplemented

    def __hash__(self):
        return hash(self._value_)

    def __add__(self, other):
        if not isinstance(other, tuple):
            raise TypeError(f'can only concatenate tuple (not "{type(other).__name__}") to tuple')
        return self._value_ + _plain(other)

    def __radd__(self, other):
        return _plain(other) + self._value_ if isinstance(other, tuple) else NotImplemented

    def __len__(self):
        return len(self._value_)

    def __iter__(self):
        return iter(self._value_)

    def __contains__(self, value):
        return _plain(value) in self._value_

    def __getitem__(self, key):
        if isinstance(key, slice):
            return self._value_[key.start:key.stop:key.step]
        return self._value_[key]

    def __mul__(self, n):
        return self._value_ * _plain(n)

    def __rmul__(self, n):
        return _plain(n) * self._value_

    def count(self, /, *args, **kwds):
        return self._value_.count(*args, **kwds)

    def index(self, /, *args, **kwds):
        return self._value_.index(*args, **kwds)
