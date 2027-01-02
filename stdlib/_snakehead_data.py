# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""@dataclass on a class of a loaded module that derives from one of the program's (compiler/ocaml/src/syntax/loaded.ml, derived):
what CPython's dataclass() writes for a class is done here as it runs, as the program's class, whose fields may come first, is not
known where the module is compiled.

A field is (name, options, kind, value): the options are those of the runtime's _dataclass_fields (1 repr, 2 compare, 4 hash, 8 init, 16
kw_only, 32 a default,
of the program's own); the kind 0 no default, 1 the value, 2 what makes it, 3 the program's own field's, whose __init__ knows."""
from _snakehead_load import _snk_above_call

__all__ = ["_snk_data_compare", "_snk_data_fields", "_snk_data_init", "_snk_data_repr"]


def _snk_data_fields(cls, base, own, of=None):
    """The class, which has the fields that its body names, checked as dataclass() does. (of: what has their values, where cls is the second form of it.)"""
    fields = []
    for name, options, kind, value in own:
        if kind == 4:
            kind = 1
        elif kind == 1:
            value = getattr(cls if of is None else of, name)
            if isinstance(value, (list, dict, set)):
                raise ValueError(f"mutable default {type(value)} for field {name} is not allowed: use default_factory")
        fields.append((name, options, kind, value))
    seen = None
    for name, options, kind, _ in _joined(_fields_of(base) or [], fields):
        if options & 24 == 8:   # (a parameter of __init__, not by keyword alone)
            if kind != 0:
                seen = name
            elif seen is not None:
                raise TypeError(f"non-default argument {name!r} follows default argument {seen!r}")
    cls._snk_own_fields = fields
    cls._snk_data_base = base
    cls._snk_data_all = _snk_data_replaced
    return cls


def _fields_of(cls):
    """All fields of a class, those of the classes above first; None where it is no dataclass."""
    own = getattr(cls, "_snk_own_fields", None)
    if own is None:
        found = _dataclass_fields(cls)
        return None if found is None else [(found[i], found[i + 1], 3 if found[i + 1] & 32 else 0, None) for i in range(0, len(found), 2)]
    return _joined(_fields_of(cls._snk_data_base) or [], own)


def _joined(above, own):
    fields = list(above)
    for f in own:
        at = [i for i, g in enumerate(fields) if g[0] == f[0]]
        if at:
            fields[at[0]] = f
        else:
            fields.append(f)
    return fields


def _programs(cls):
    """The names of the fields that the program's class has; None where that is no dataclass."""
    while getattr(cls, "_snk_own_fields", None) is not None:
        cls = cls._snk_data_base
    found = _dataclass_fields(cls)
    return None if found is None else found[::2]


def _listed(names):
    names = [repr(n) for n in names]
    if len(names) == 1:
        return names[0]
    return " and ".join(names) if len(names) == 2 else ", ".join(names[:-1]) + ", and " + names[-1]


def _snk_data_init(self, cls, args, kws):
    fields = _fields_of(cls)
    shown = cls.__qualname__ + ".__init__()"
    taken = [f for f in fields if f[1] & 8]
    placed = [f for f in taken if not f[1] & 16]
    if len(args) > len(placed):
        least = len([f for f in placed if f[2] == 0]) + 1
        count = f"from {least} to {len(placed) + 1}" if least != len(placed) + 1 else str(least)
        raise TypeError(f"{shown} takes {count} positional argument{'' if len(placed) == 0 else 's'} but {len(args) + 1} were given")
    given = {}
    for f, value in zip(placed, args):
        given[f[0]] = value
    names = [f[0] for f in taken]
    for k in kws:
        if k not in names:
            raise TypeError(f"{shown} got an unexpected keyword argument '{k}'")
        if k in given:
            raise TypeError(f"{shown} got multiple values for argument '{k}'")
        given[k] = kws[k]
    for only, what in ((0, "positional"), (16, "keyword-only")):
        missing = [f[0] for f in taken if f[2] == 0 and f[1] & 16 == only and f[0] not in given]
        if missing:
            raise TypeError(f"{shown} missing {len(missing)} required {what} argument{'' if len(missing) == 1 else 's'}: {_listed(missing)}")
    programs = _programs(cls)
    up, own = {}, []
    for name, options, kind, value in fields:
        if name in given:
            value = given[name]
        elif kind == 2:
            value = value()
        elif kind != 1:
            continue
        if programs is not None and name in programs and options & 8:
            up[name] = value
        else:
            own.append((name, value))
    if programs is not None:
        _snk_above_call(cls, self, "$init", (), up)
    for name, value in own:
        setattr(self, name, value)
    after = getattr(self, "_snk_post_init", None)
    if after is not None:
        after()


def _snk_data_repr(self, cls):
    shown = [f"{f[0]}={getattr(self, f[0])!r}" for f in _fields_of(cls) if f[1] & 1]
    return f"{type(self).__qualname__}({', '.join(shown)})"


def _snk_data_compare(self, other, cls, op):
    if type(other) is not type(self):
        return NotImplemented
    names = [f[0] for f in _fields_of(cls) if f[1] & 2]
    a = tuple([getattr(self, n) for n in names])
    b = tuple([getattr(other, n) for n in names])
    return a == b if op == 0 else a < b if op == 1 else a <= b if op == 2 else a > b if op == 3 else a >= b


def _snk_data_replaced(cls):
    """What dataclasses.fields() has of the class (_dyn_dataclasses): each field's name and options by turns."""
    fields = _fields_of(cls)
    return None if fields is None else [x for f in fields for x in (f[0], f[1])]
