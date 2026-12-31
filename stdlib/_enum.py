# SPDX-License-Identifier: MIT
# snakehead: dynamic
"""_enum: the base class of an Enum in dynamic code.

`from enum import Enum` in a dynamic module (and at the REPL's prompt) means this class: a class
derived from it is an ordinary one whose members are its objects (compiler/ocaml/src/semantic/dynamic.ml
writes them as class attributes, and `__members__`, the dict of them by name). In typed code an
Enum is a value of the compiler's own. The names in `_x_` are for the code the compiler writes.
"""


class Enum:
    def __init__(self, member_name_, member_value_):
        if type(self) in (Enum, IntEnum, StrEnum):
            raise TypeError(
                "an Enum made by a call is supported as NAME = Enum('NAME', names) at a module's top"
            )
        self._name_ = member_name_
        self._value_ = member_value_
        self._sort_order_ = 0

    @property
    def name(self) -> str:
        return self._name_

    @property
    def value(self):
        return self._value_

    def __repr__(self):
        return f"<{type(self).__name__}.{self._name_}: {self._value_!r}>"

    def __str__(self):
        return f"{type(self).__name__}.{self._name_}"

    def __hash__(self):
        return hash(self._name_)

    def __copy__(self):
        return self

    def __deepcopy__(self, memo):
        return self

    @staticmethod
    def _add_(members, member):
        """A new member: the earlier one of its value, where it only gives that another name."""
        for m in members.values():
            if m._value_ == member._value_:
                members[member._name_] = m
                return m
            member._sort_order_ = (
                m._sort_order_ + 1
            )  # (its place among the members, aliases left out)
        members[member._name_] = member
        return member

    @staticmethod
    def _auto_(members, name, start):
        """auto(): one more than the largest value so far, `start` for the first."""
        values = []
        for m in members.values():
            if not isinstance(m._value_, (int, float)):
                raise TypeError("unable to sort non-numeric values")
            values.append(m._value_)
        return max(values) + 1 if values else start

    @staticmethod
    def _in_order_(members, order):
        """`_order_` in the class: the names of its members, but the aliases, as they are defined."""
        if isinstance(order, str):
            order = order.replace(",", " ").split()
        names = [n for n, m in members.items() if m._name_ == n]
        order = [n for n in order if n not in members or n in names]
        if order and order != names:
            raise TypeError(f"member order does not match _order_:\n  {names!r}\n  {order!r}")


def own(x):
    """Whether x is an object that may have a reflected operator of its own, which is given the member itself."""
    return x is not None and not isinstance(x, (int, float, str, bytes, list, tuple, dict, set, Enum))


def plain(v):
    """An IntEnum's or a StrEnum's member as the int or the str it is, another value as it is."""
    return v._value_ if isinstance(v, (IntEnum, StrEnum)) else v


def number(v) -> bool:
    return isinstance(v, (int, float))


class IntEnum(Enum):
    """Its members are ints: what an int does is done with their values (and the runtime takes one
    where an int is expected: enum_prim)."""

    def __str__(self):
        return str(self._value_)

    def __format__(self, spec):
        return format(self._value_, spec)

    def __int__(self):
        return self._value_

    def __index__(self):
        return self._value_

    def __float__(self):
        return float(self._value_)

    def __bool__(self):
        return self._value_ != 0

    def __hash__(self):
        return hash(self._value_)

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

    def __round__(self, ndigits=None):
        return round(self._value_, ndigits)

    def __eq__(self, other):
        return self._value_ == plain(other)

    def __ne__(self, other):
        return self._value_ != plain(other)

    def __lt__(self, other):
        return self._value_ < plain(other) if number(other) else NotImplemented

    def __le__(self, other):
        return self._value_ <= plain(other) if number(other) else NotImplemented

    def __gt__(self, other):
        return self._value_ > plain(other) if number(other) else NotImplemented

    def __ge__(self, other):
        return self._value_ >= plain(other) if number(other) else NotImplemented

    def __add__(self, other):
        return self._value_ + plain(other) if number(other) else NotImplemented

    def __radd__(self, other):
        return other + self._value_ if number(other) else NotImplemented

    def __sub__(self, other):
        return self._value_ - plain(other) if number(other) else NotImplemented

    def __rsub__(self, other):
        return other - self._value_ if number(other) else NotImplemented

    def __mul__(self, other):
        if other is None or own(other) and hasattr(other, "__rmul__"):
            return NotImplemented
        return self._value_ * plain(other)

    def __rmul__(self, other):
        return other * self._value_

    def __truediv__(self, other):
        return self._value_ / plain(other) if number(other) else NotImplemented

    def __rtruediv__(self, other):
        return other / self._value_ if number(other) else NotImplemented

    def __floordiv__(self, other):
        return self._value_ // plain(other) if number(other) else NotImplemented

    def __rfloordiv__(self, other):
        return other // self._value_ if number(other) else NotImplemented

    def __mod__(self, other):
        return self._value_ % plain(other) if number(other) else NotImplemented

    def __rmod__(self, other):
        return other % self._value_ if number(other) else NotImplemented

    def __pow__(self, other):
        return self._value_ ** plain(other) if number(other) else NotImplemented

    def __rpow__(self, other):
        return other**self._value_ if number(other) else NotImplemented

    def __lshift__(self, other):
        return self._value_ << plain(other) if number(other) else NotImplemented

    def __rlshift__(self, other):
        return other << self._value_ if number(other) else NotImplemented

    def __rshift__(self, other):
        return self._value_ >> plain(other) if number(other) else NotImplemented

    def __rrshift__(self, other):
        return other >> self._value_ if number(other) else NotImplemented

    def __and__(self, other):
        return self._value_ & plain(other) if number(other) else NotImplemented

    def __rand__(self, other):
        return other & self._value_ if number(other) else NotImplemented

    def __or__(self, other):
        return self._value_ | plain(other) if number(other) else NotImplemented

    def __ror__(self, other):
        return other | self._value_ if number(other) else NotImplemented

    def __xor__(self, other):
        return self._value_ ^ plain(other) if number(other) else NotImplemented

    def __rxor__(self, other):
        return other ^ self._value_ if number(other) else NotImplemented

    def __divmod__(self, other):
        return divmod(self._value_, plain(other))

    def __rdivmod__(self, other):
        return divmod(other, self._value_)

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

    def conjugate(self):
        return self._value_.conjugate()

    def is_integer(self):
        return self._value_.is_integer()

    def as_integer_ratio(self):
        return self._value_.as_integer_ratio()

    def bit_length(self):
        return self._value_.bit_length()

    def bit_count(self):
        return self._value_.bit_count()

    def to_bytes(self, *args, **kwds):
        return self._value_.to_bytes(*args, **kwds)


class StrEnum(Enum):
    """Its members are strs, as an IntEnum's are ints."""

    @staticmethod
    def _auto_(members, name, start):
        """auto(): the member's name in lower case."""
        return name.lower()

    def __str__(self):
        return self._value_

    def __format__(self, spec):
        return format(self._value_, spec)

    def __hash__(self):
        return hash(self._value_)

    def __len__(self):
        return len(self._value_)

    def __iter__(self):
        return iter(self._value_)

    def __contains__(self, part):
        return plain(part) in self._value_

    def __getitem__(self, key):
        return self._value_[key]

    def __eq__(self, other):
        return self._value_ == plain(other)

    def __ne__(self, other):
        return self._value_ != plain(other)

    def __lt__(self, other):
        return self._value_ < plain(other) if isinstance(other, str) else NotImplemented

    def __le__(self, other):
        return (
            self._value_ <= plain(other) if isinstance(other, str) else NotImplemented
        )

    def __gt__(self, other):
        return self._value_ > plain(other) if isinstance(other, str) else NotImplemented

    def __ge__(self, other):
        return (
            self._value_ >= plain(other) if isinstance(other, str) else NotImplemented
        )

    def __add__(self, other):
        if own(other) and hasattr(other, "__radd__"):
            return NotImplemented
        return self._value_ + plain(other)

    def __radd__(self, other):
        return other + self._value_ if isinstance(other, str) else NotImplemented

    def __mul__(self, n):
        if own(n) and hasattr(n, "__rmul__"):
            return NotImplemented
        return self._value_ * n

    def __rmul__(self, n):
        return n * self._value_

    def __mod__(self, args):
        return self._value_ % args

    def capitalize(self, *args, **kwds):
        return self._value_.capitalize(*args, **kwds)

    def casefold(self, *args, **kwds):
        return self._value_.casefold(*args, **kwds)

    def center(self, *args, **kwds):
        return self._value_.center(*args, **kwds)

    def count(self, *args, **kwds):
        return self._value_.count(*args, **kwds)

    def encode(self, *args, **kwds):
        return self._value_.encode(*args, **kwds)

    def endswith(self, *args, **kwds):
        return self._value_.endswith(*args, **kwds)

    def expandtabs(self, *args, **kwds):
        return self._value_.expandtabs(*args, **kwds)

    def find(self, *args, **kwds):
        return self._value_.find(*args, **kwds)

    def format(self, *args, **kwds):
        return self._value_.format(*args, **kwds)

    def format_map(self, *args, **kwds):
        return self._value_.format_map(*args, **kwds)

    def index(self, *args, **kwds):
        return self._value_.index(*args, **kwds)

    def isalnum(self, *args, **kwds):
        return self._value_.isalnum(*args, **kwds)

    def isalpha(self, *args, **kwds):
        return self._value_.isalpha(*args, **kwds)

    def isascii(self, *args, **kwds):
        return self._value_.isascii(*args, **kwds)

    def isdecimal(self, *args, **kwds):
        return self._value_.isdecimal(*args, **kwds)

    def isdigit(self, *args, **kwds):
        return self._value_.isdigit(*args, **kwds)

    def isidentifier(self, *args, **kwds):
        return self._value_.isidentifier(*args, **kwds)

    def islower(self, *args, **kwds):
        return self._value_.islower(*args, **kwds)

    def isnumeric(self, *args, **kwds):
        return self._value_.isnumeric(*args, **kwds)

    def isprintable(self, *args, **kwds):
        return self._value_.isprintable(*args, **kwds)

    def isspace(self, *args, **kwds):
        return self._value_.isspace(*args, **kwds)

    def istitle(self, *args, **kwds):
        return self._value_.istitle(*args, **kwds)

    def isupper(self, *args, **kwds):
        return self._value_.isupper(*args, **kwds)

    def join(self, *args, **kwds):
        return self._value_.join(*args, **kwds)

    def ljust(self, *args, **kwds):
        return self._value_.ljust(*args, **kwds)

    def lower(self, *args, **kwds):
        return self._value_.lower(*args, **kwds)

    def lstrip(self, *args, **kwds):
        return self._value_.lstrip(*args, **kwds)

    def partition(self, *args, **kwds):
        return self._value_.partition(*args, **kwds)

    def removeprefix(self, *args, **kwds):
        return self._value_.removeprefix(*args, **kwds)

    def removesuffix(self, *args, **kwds):
        return self._value_.removesuffix(*args, **kwds)

    def replace(self, *args, **kwds):
        return self._value_.replace(*args, **kwds)

    def rfind(self, *args, **kwds):
        return self._value_.rfind(*args, **kwds)

    def rindex(self, *args, **kwds):
        return self._value_.rindex(*args, **kwds)

    def rjust(self, *args, **kwds):
        return self._value_.rjust(*args, **kwds)

    def rpartition(self, *args, **kwds):
        return self._value_.rpartition(*args, **kwds)

    def rsplit(self, *args, **kwds):
        return self._value_.rsplit(*args, **kwds)

    def rstrip(self, *args, **kwds):
        return self._value_.rstrip(*args, **kwds)

    def split(self, *args, **kwds):
        return self._value_.split(*args, **kwds)

    def splitlines(self, *args, **kwds):
        return self._value_.splitlines(*args, **kwds)

    def startswith(self, *args, **kwds):
        return self._value_.startswith(*args, **kwds)

    def strip(self, *args, **kwds):
        return self._value_.strip(*args, **kwds)

    def swapcase(self, *args, **kwds):
        return self._value_.swapcase(*args, **kwds)

    def title(self, *args, **kwds):
        return self._value_.title(*args, **kwds)

    def translate(self, *args, **kwds):
        return self._value_.translate(*args, **kwds)

    def upper(self, *args, **kwds):
        return self._value_.upper(*args, **kwds)

    def zfill(self, *args, **kwds):
        return self._value_.zfill(*args, **kwds)
