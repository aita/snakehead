# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""_flags: Flag and IntFlag in dynamic code, beside _enum's Enum.

A class derived from one has its members in `__members__`, as an Enum's, and what a Flag knows of them
in `_flags_`, a Flags. A member of one bit is one of the class's (for m in C); one of several bits, or
of none, has only its name there, and a `_sort_order_` below 0. What members combine to is a member
without a name of its own, made when it is first asked for and kept by its value.
"""

from enum import Enum

from _enum import number, own
from _enum import plain as plain_enum
from _snakehead_pickle import blank


class FlagBoundary(Enum):
    """What becomes of a value with bits that no member has"""

    STRICT = "strict"
    CONFORM = "conform"
    EJECT = "eject"
    KEEP = "keep"

    def __str__(self):
        return self._value_


STRICT = FlagBoundary.STRICT
CONFORM = FlagBoundary.CONFORM
EJECT = FlagBoundary.EJECT
KEEP = FlagBoundary.KEEP


class Flags:
    def __init__(self, boundary):
        self.boundary = boundary
        self.mask = 0  # every bit that a member has
        self.singles = 0  # those that are a member
        self.bits = 0  # all up to the greatest
        self.by_value = {}
        self.in_order = True  # the members by their values, or as they are defined


def plain(v):
    """A member that is an int or a str as that, another value as it is."""
    return v._value_ if isinstance(v, IntFlag) else plain_enum(v)


def bits_of(value):
    while value:
        bit = value & (~value + 1)
        yield bit
        value ^= bit


def text_of(value, digits):
    """The bits after the sign's, `digits` of them at least: 0b0 101, and 0b1 010 of a negative number."""
    n = max(value.bit_length(), digits)
    text = "".join(["1" if value >> k & 1 else "0" for k in range(n - 1, -1, -1)])
    return f"0b{int(value < 0)} {text}"


class Flag(Enum):
    @property
    def name(self):
        return self._name_

    @staticmethod
    def _auto_(last_values, name, start):
        """auto(): the bit after the greatest so far."""
        if not last_values:
            return start
        last_value = max(last_values)
        try:
            return 2 ** last_value.bit_length()
        except Exception:
            raise TypeError(f"invalid flag value {last_value!r}") from None

    @classmethod
    def _new_flags_(cls, boundary):
        return Flags(STRICT if boundary is None else boundary)

    @staticmethod
    def _add_flag_(members, flags, member):
        """A new member: the earlier one of its value, where it only gives that another name."""
        value = member._value_
        single = False
        if isinstance(value, int):
            flags.mask |= value
            single = value > 0 and value & (value - 1) == 0
            if single:
                flags.singles |= value
        flags.bits = 2 ** flags.mask.bit_length() - 1
        found = flags.by_value.get(value)
        if found is None:
            found = member
            flags.by_value[value] = member
            member._sort_order_ = (
                len([m for m in members.values() if m._sort_order_ >= 0])
                if single
                else -1
            )
        members[member._name_] = found
        return found

    @staticmethod
    def _all_made_(members, flags):
        values = [
            m._value_
            for n, m in members.items()
            if m._sort_order_ >= 0 and n == m._name_
        ]
        flags.in_order = values == sorted(values)

    @classmethod
    def _parts_(cls, value):
        """The members of one bit that value has."""
        flags = cls._flags_
        parts = [flags.by_value.get(bit) for bit in bits_of(value & flags.mask)]
        return parts if flags.in_order else sorted(parts, key=lambda m: m._sort_order_)

    @classmethod
    def _of_(cls, value):
        """cls(value), for the operators."""
        found = cls._flags_.by_value.get(value)
        if found is not None:
            return found
        found = cls._missed_(value)
        if found is None:
            raise ValueError(f"{value!r} is not a valid {cls.__qualname__}")
        return found

    @classmethod
    def _is_member_(cls, found):
        return isinstance(found, cls) or (
            cls._flags_.boundary is EJECT and isinstance(found, int)
        )

    @classmethod
    def _contained_(cls, value):
        if isinstance(value, cls) or value in cls._flags_.by_value:
            return True
        try:
            return isinstance(cls._missing_(value), cls)
        except ValueError:
            return False

    @classmethod
    def _missing_(cls, value):
        """The member of value's bits, by what the class's boundary says of those that no member has."""
        if not isinstance(value, int):
            raise ValueError(f"{value!r} is not a valid {cls.__qualname__}")
        flags = cls._flags_
        value = plain(value)
        known = flags.by_value.get(value)
        if known is not None:
            return known
        negative = None
        if not ~flags.bits <= value <= flags.bits or value & (flags.bits ^ flags.mask):
            if flags.boundary is STRICT:
                n = max(value.bit_length(), flags.mask.bit_length())
                raise ValueError(
                    f"{cls!r} invalid value {value!r}\n    given {text_of(value, n)}\n  allowed {text_of(flags.mask, n)}"
                )
            if flags.boundary is CONFORM:
                value = value & flags.mask
            elif flags.boundary is EJECT:
                return value
            elif flags.boundary is KEEP:
                if value < 0:
                    value += max(flags.bits + 1, 2 ** value.bit_length())
            else:
                raise ValueError(f"{cls!r} unknown flag boundary {flags.boundary!r}")
        if value < 0:
            negative = value
            value += flags.bits + 1
        unknown = value & ~flags.mask
        if unknown and flags.boundary is not KEEP:
            raise ValueError(
                f"{cls.__name__}({value!r}) -->  unknown values {unknown!r} [{text_of(unknown, 0)}]"
            )
        made = blank(cls)
        made._value_ = value
        made._sort_order_ = -1
        made._name_ = None
        parts = cls._parts_(value & flags.singles)
        combined = 0
        for m in parts:
            combined |= m._value_
        if value & ~flags.singles:
            for m in cls.__members__.values():
                if m not in parts and m._value_ and m._value_ & value == m._value_:
                    parts.append(m)
                    combined |= m._value_
        unknown = value ^ combined
        if combined:
            made._name_ = "|".join([m._name_ for m in parts])
            if unknown and flags.boundary is STRICT:
                raise ValueError(f"{cls!r}: no members with value {unknown!r}")
            if unknown:
                made._name_ += f"|{unknown!r}"
        made = flags.by_value.setdefault(value, made)
        if negative is not None:
            flags.by_value[negative] = made
        return made

    def __contains__(self, other):
        if not isinstance(other, type(self)):
            raise TypeError(
                f"unsupported operand type(s) for 'in': {type(other).__qualname__!r} and {type(self).__qualname__!r}"
            )
        return other._value_ & self._value_ == other._value_

    def __iter__(self):
        return iter(type(self)._parts_(self._value_))

    def __len__(self):
        return self._value_.bit_count()

    def __repr__(self):
        name = type(self).__name__
        if self._name_ is None:
            return f"<{name}: {self._value_!r}>"
        return f"<{name}.{self._name_}: {self._value_!r}>"

    def __str__(self):
        name = type(self).__name__
        if self._name_ is None:
            return f"{name}({self._value_!r})"
        return f"{name}.{self._name_}"

    def __bool__(self):
        return self._value_ != 0

    def _bits_(self, other):
        """The bits of the other operand, None where it is none."""
        if not isinstance(other, type(self)):
            return None
        for flag in (self, other):
            if flag._value_ is None:
                raise TypeError(f"'{flag}' cannot be combined with other flags")
        return other._value_

    def __or__(self, other):
        value = self._bits_(other)
        return (
            NotImplemented if value is None else type(self)._of_(self._value_ | value)
        )

    def __and__(self, other):
        value = self._bits_(other)
        return (
            NotImplemented if value is None else type(self)._of_(self._value_ & value)
        )

    def __xor__(self, other):
        value = self._bits_(other)
        return (
            NotImplemented if value is None else type(self)._of_(self._value_ ^ value)
        )

    def __ror__(self, other):
        value = self._bits_(other)
        return (
            NotImplemented if value is None else type(self)._of_(self._value_ | value)
        )

    def __rand__(self, other):
        value = self._bits_(other)
        return (
            NotImplemented if value is None else type(self)._of_(self._value_ & value)
        )

    def __rxor__(self, other):
        value = self._bits_(other)
        return (
            NotImplemented if value is None else type(self)._of_(self._value_ ^ value)
        )

    def __invert__(self):
        flags = type(self)._flags_
        if flags.boundary in (EJECT, KEEP):
            return type(self)._of_(~self._value_)
        return type(self)._of_(flags.singles & ~self._value_)


class IntFlag(Flag):
    """Its members are ints too, as an IntEnum's: what an int does is done with their values."""

    @staticmethod
    def _as_(value):
        return int(*value) if isinstance(value, tuple) else int(value)

    @classmethod
    def _blank_(cls, *args):
        made = blank(cls)
        made._held_ = int(*args)
        return made

    @classmethod
    def _new_plain_(cls, *args):
        return cls._blank_(*args)

    @classmethod
    def _new_flags_(cls, boundary):
        return Flags(KEEP if boundary is None else boundary)

    def _bits_(self, other):
        return plain(other) if isinstance(other, int) else None

    def __str__(self):
        return str(self._value_)

    def __format__(self, spec):
        return str(self) if spec == "" else format(self._value_, spec)

    def __int__(self):
        return self._value_

    def __index__(self):
        return self._value_

    def __float__(self):
        return float(self._value_)

    def __hash__(self):
        return hash(self._value_)

    def __neg__(self):
        return -self._value_

    def __pos__(self):
        return self._value_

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


class EnumCheck(Enum):
    CONTINUOUS = "no skipped integer values"
    NAMED_FLAGS = "multi-flag aliases may not contain unnamed flags"
    UNIQUE = "one name per value"


CONTINUOUS = EnumCheck.CONTINUOUS
NAMED_FLAGS = EnumCheck.NAMED_FLAGS
UNIQUE = EnumCheck.UNIQUE


def show_flag_values(value):
    return list(bits_of(plain(value)))


class verify:
    """The class decorator that checks an Enum's members."""

    def __init__(self, *checks):
        self.checks = checks

    def __call__(self, enumeration):
        flags = issubclass(enumeration, Flag)
        kind = "flag" if flags else "enum"
        members = enumeration.__members__
        for check in self.checks:
            if check is UNIQUE:
                names = [(n, m._name_) for n, m in members.items() if n != m._name_]
                if names:
                    raise ValueError(
                        f"aliases found in {enumeration!r}: "
                        + ", ".join([f"{alias} -> {name}" for alias, name in names])
                    )
            elif check is CONTINUOUS:
                values = {m._value_ for m in enumeration}
                if len(values) < 2:
                    continue
                low, high = min(values), max(values)
                if flags:
                    wanted = [
                        2**i for i in range(low.bit_length(), high.bit_length() - 1)
                    ]
                else:
                    wanted = list(range(low + 1, high))
                missing = [str(i) for i in wanted if i not in values]
                if missing:
                    raise ValueError(
                        f"invalid {kind} {enumeration.__name__!r}: missing values {', '.join(missing)}"[
                            :256
                        ]
                    )
            elif check is NAMED_FLAGS:
                self.named(enumeration, members)
        return enumeration

    def named(self, enumeration, members):
        single = [m._value_ for m in enumeration]
        names = []
        value = 0
        for name, m in members.items():
            if (m._name_ == name and m._sort_order_ >= 0) or m._value_ < 0:
                continue
            missed = [bit for bit in bits_of(m._value_) if bit not in single]
            if missed:
                names.append(name)
                for bit in missed:
                    value |= bit
        if names:
            if len(names) == 1:
                alias = f"alias {names[0]} is missing"
            else:
                alias = f"aliases {', '.join(names[:-1])} and {names[-1]} are missing"
            of = "value" if value & (value - 1) == 0 else "combined values of"
            raise ValueError(
                f"invalid Flag {enumeration.__name__!r}: {alias} {of} 0x{value:x} [use enum.show_flag_values(value) for details]"
            )
