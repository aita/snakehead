# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""Descriptors of dynamic code: x = Typed(int) in a class's body, Typed a class with a __get__, a __set__ or a __delete__
(compiler/ocaml/src/syntax/descriptors.ml). The class has a property x, whose functions are these; the object under _snk_descr_x is
the descriptor, and what an object of the class has of its own by the name x, in its __dict__, is its _snk_cached_x.
"""


def held(name):
    return "_snk_cached_" + name


def is_data(d):
    return hasattr(d, "_snk_descr_set") or hasattr(d, "_snk_descr_delete")


def read(obj, name, d):
    """obj.x"""
    if not is_data(d) and hasattr(obj, held(name)):
        return getattr(obj, held(name))
    if hasattr(d, "_snk_descr_get"):
        return d._snk_descr_get(obj, type(obj))
    return getattr(obj, held(name), d)


def write(obj, name, d, value):
    """obj.x = value"""
    if hasattr(d, "_snk_descr_set"):
        d._snk_descr_set(obj, value)
    elif hasattr(d, "_snk_descr_delete"):
        raise AttributeError("__set__")
    else:
        setattr(obj, held(name), value)


def delete(obj, name, d):
    """del obj.x"""
    if hasattr(d, "_snk_descr_delete"):
        d._snk_descr_delete(obj)
    elif hasattr(d, "_snk_descr_set"):
        raise AttributeError("__delete__")
    elif hasattr(obj, held(name)):
        delattr(obj, held(name))
    else:
        raise AttributeError(f"{type(obj).__name__!r} object has no attribute {name!r}")


def set_name(d, cls, name):
    """d.__set_name__(cls, name), when the class statement ends"""
    if not hasattr(d, "_snk_descr_name"):  # (what a function gave, which may give others)
        return
    try:
        d._snk_descr_name(cls, name)
    except BaseException as e:
        e.add_note(
            f"Error calling __set_name__ on {type(d).__name__!r} instance {name!r} in {cls.__name__!r}"
        )
        raise


def checked(value, name):
    """A value that a class has by then: no descriptor, whose class the compiler did not see"""
    t = type(value)
    if hasattr(t, "_snk_descr_get") or hasattr(t, "_snk_descr_set") or hasattr(t, "_snk_descr_delete"):
        raise TypeError(
            f"{name}, a descriptor of the class {t.__name__!r}, given to a class this way is not supported by Snakehead yet: write {name} = {t.__name__}(...) in the class's body"
        )


def given(value, name):
    """The value that cls.name = value stores"""
    checked(value, name)
    return value


def given_store(obj, value, name):
    """The value that setattr(obj, name, value) stores"""
    if isinstance(obj, type):
        checked(value, name)
    return value


def of_class(d, cls):
    """C.x"""
    return d._snk_descr_get(None, cls) if hasattr(d, "_snk_descr_get") else d


class Method:
    """f.__get__(obj, type(obj)) of a function f"""

    def __init__(self, func, obj):
        self.__func__ = func
        self.__self__ = obj

    def __call__(self, *args, **kwds):
        return self.__func__(self.__self__, *args, **kwds)


def bind(f, obj, owner=None):
    """f.__get__(obj, owner)"""
    if hasattr(f, "_snk_descr_get"):
        return f._snk_descr_get(obj, owner)
    if type(f).__name__ != "function":
        raise AttributeError(f"{type(f).__name__!r} object has no attribute '__get__'")
    return f if obj is None else Method(f, obj)
