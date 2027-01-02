# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""What dynamic code asks of classes: C.__mro__, C.mro(), C.__bases__, C.__base__, C.__subclasses__(), a class's __dict__ and dir().

A module of a program that asks such a thing says of each class, after its statement, what was written there
(compiler/ocaml/src/syntax/class_facts.ml): noted(C, bases, names, line, attributes). A base that is no value here is its name in a str.
Of a built-in type the runtime knows them; of a class that no module spoke of, each of these is an error that says so.
"""

from _dyn_class_parts import about, attributes
from _dyn_vars import object_dict


class Facts:
    def __init__(self, bases, names, line, attributes):
        self.bases = bases
        self.names = (
            names  # in the order of the body, each with what it is: a "function", ...
        )
        self.line = line
        self.attributes = attributes  # what its methods store in self


# object's names, in the order of its __dict__
OBJECT = (
    "__new__ __repr__ __hash__ __str__ __getattribute__ __setattr__ __delattr__ __lt__ __le__ __eq__ __ne__ __gt__ __ge__ __init__ "
    "__reduce_ex__ __reduce__ __getstate__ __subclasshook__ __init_subclass__ __format__ __sizeof__ __dir__ __class__ __doc__"
)
facts = {}
order = []


def noted(cls, bases, names, line, attributes):
    if cls not in facts:
        order.append(cls)
    facts[cls] = Facts(bases, names, line, attributes)


def given(cls, name):
    """cls.name = value, somewhere: a name more, where cls is a class."""
    if isinstance(cls, type) and cls in facts and isinstance(name, str):
        facts[cls].names.setdefault(name, "value")


def refuse(what, cls):
    raise TypeError(
        f"{what} of the class {cls.__name__} is not supported by Snakehead yet"
    )


def bases_of(cls):
    known = facts.get(cls)
    if known is not None:
        for base in known.bases:
            if isinstance(base, str):
                raise TypeError(
                    f"the bases of the class {cls.__name__} are not supported by Snakehead yet: {base} is no value here"
                )
        return known.bases if known.bases else (object,)
    base, names = about(cls)
    # (a library's class may have a base that is none of its own: an exception's and an Enum's are what they are)
    if (
        names is None
        and not issubclass(cls, BaseException)
        and cls.__name__ not in ("Enum", "Flag")
    ):
        refuse("the bases", cls)
    return () if base is None else (base,)


def class_bases(cls):
    return bases_of(cls) if isinstance(cls, type) else cls.__bases__


def class_base(cls):
    if not isinstance(cls, type):
        return cls.__base__
    bases = bases_of(cls)
    if not bases:
        return None
    best = bases[0]  # (the first of those below the built-in type that the others are)
    for base in bases[1:]:
        if built_in(base) is not built_in(best) and issubclass(
            built_in(base), built_in(best)
        ):
            best = base
    return best


def built_in(cls):
    """The first built-in type of the class's order."""
    for c in order_of(cls):
        if c not in facts and about(c)[1] is not None:
            return c
    return object


def merged(lists):
    """C3: the first head that stands in no tail, again and again (a class statement without such an order is refused before)."""
    out = []
    lists = [l for l in lists if l]
    while lists:
        for l in lists:
            head = l[0]
            if not any(head in other[1:] for other in lists):
                break
        else:
            raise TypeError(
                "Cannot create a consistent method resolution order (MRO) for bases"
            )
        out.append(head)
        lists = [rest for rest in [l[1:] if l[0] is head else l for l in lists] if rest]
    return out


def order_of(cls):
    bases = bases_of(cls)
    return [cls] + merged([order_of(b) for b in bases] + [list(bases)])


def class_mro(cls):
    return tuple(order_of(cls)) if isinstance(cls, type) else cls.__mro__


def class_mro_list(cls):
    return order_of(cls) if isinstance(cls, type) else cls.mro()


def class_subclasses(cls):
    if not isinstance(cls, type):
        return cls.__subclasses__()
    if cls not in facts:
        refuse("the __subclasses__()", cls)
    return [c for c in order if cls in facts[c].bases]


class StaticMethod:
    def __init__(self, func):
        self.__func__ = func

    def __call__(self, *args, **kwds):
        return self.__func__(*args, **kwds)

    def __repr__(self):
        return f"<staticmethod({self.__func__!r})>"


class ClassMethod:
    def __init__(self, func):
        self.__func__ = func

    def __repr__(self):
        return f"<classmethod({self.__func__!r})>"


class Slot:
    """What a class's __dict__ has for the names that objects of the class have, and for a property"""

    def __init__(self, text):
        self._snk_text = text

    def __repr__(self):
        return self._snk_text


class ObjectMethod:
    """A method that object has"""

    def __init__(self, name):
        self.__name__ = name

    def __call__(self, *args, **kwds):
        raise TypeError(
            f"object.__dict__[{self.__name__!r}] called is not supported by Snakehead yet"
        )

    def __repr__(self):
        if self.__name__ in ("__init__", "__repr__", "__hash__", "__str__", "__eq__"):
            return f"<slot wrapper {self.__name__!r} of 'object' objects>"
        return f"<method {self.__name__!r} of 'object' objects>"


def annotate(format):
    raise TypeError(
        "the __annotate_func__ of a class is not supported by Snakehead yet"
    )


class ClassDict:
    """A class's __dict__, which reads the class."""

    def __init__(self, cls):
        self._snk_cls = cls
        self._snk_names = facts[cls].names

    def __getitem__(self, name):
        kind = self._snk_names.get(name) if isinstance(name, str) else None
        if kind is None:
            raise KeyError(name)
        cls = self._snk_cls
        if kind == "none":
            return None
        if kind.startswith("="):  # (the docstring)
            return kind[1:]
        if kind == "static":
            return StaticMethod(getattr(cls, name))
        if kind == "class":
            return ClassMethod(getattr(cls, name))
        held = getattr(cls, "_snk_descr_" + name, None)
        if held is not None and not any(getattr(c, "_snk_descr_" + name, None) is held for c in order_of(cls)[1:]):
            return held  # (a descriptor: _dyn_descriptors.py)
        if kind == "property":
            return Slot("<property object>")
        if kind == "slot":
            return Slot(f"<attribute {name!r} of {cls.__name__!r} objects>")
        if name == "__firstlineno__":
            return facts[cls].line
        if name == "__static_attributes__":
            return facts[cls].attributes
        if name == "__annotate_func__":
            return annotate
        if kind == "facts":
            raise TypeError(
                f"{name} of a class's __dict__ is not supported by Snakehead yet"
            )
        return getattr(cls, name)

    def get(self, name, default=None):
        return self[name] if name in self else default

    def __contains__(self, name):
        return name in self._snk_names

    def __iter__(self):
        return iter(list(self._snk_names))

    def __len__(self):
        return len(self._snk_names)

    def keys(self):
        return self._snk_names.keys()

    def values(self):
        return [self[name] for name in self._snk_names]

    def items(self):
        return [(name, self[name]) for name in self._snk_names]

    def copy(self):
        return dict(self.items())

    def __repr__(self):
        return f"mappingproxy({self.copy()!r})"

    def __setitem__(self, name, value):
        raise TypeError("'mappingproxy' object does not support item assignment")

    def __delitem__(self, name):
        raise TypeError("'mappingproxy' object does not support item deletion")


def names_in(cls):
    """The names that the class itself gives."""
    known = facts.get(cls)
    if known is not None:
        return list(known.names)
    names = about(cls)[1]
    if names is None:
        refuse("the names", cls)
    return names.split()


def any_dict(x):
    if not isinstance(x, type):
        return object_dict(x)
    if x is object:
        return {
            name: Slot("<attribute '__class__' of 'object' objects>")
            if name == "__class__"
            else "The base class of the class hierarchy.\n\nWhen called, it accepts no arguments and returns a new featureless\n"
            "instance that has no instance attributes and cannot be given any.\n"
            if name == "__doc__"
            else ObjectMethod(name)
            for name in OBJECT.split()
        }
    if x not in facts:
        refuse("the __dict__", x)
    return ClassDict(x)


# what CPython gives every module that it loads
_of_modules = ["__builtins__", "__cached__", "__doc__", "__file__", "__loader__", "__name__", "__package__", "__spec__"]


def module_dir(m):
    """dir(m) of a module that importlib gave"""
    given = getattr(m, "_snk_names", None)
    if given is None:
        raise TypeError("dir() of a module that the program itself imports is not supported by Snakehead yet")
    names = {n for n in given.split() if not n.startswith("_snk_")}
    names.update(_of_modules)
    return sorted(names)


def any_dir(x):
    if type(x).__name__ == "module":
        return module_dir(x)
    names = set()
    of = x if isinstance(x, type) else type(x)
    for cls in order_of(of):
        if of is not x and cls in facts and "__dir__" in facts[cls].names:
            return sorted(cls.__dir__(x))
        names.update(names_in(cls))
    if x is not of and of in facts and "__dict__" in names:
        names.update(object_dict(x))
    given = attributes(x)  # (a function's own)
    if given is not None:
        names.update(given)
    return sorted(names)
