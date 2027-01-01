# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""o.x, o.x = v and del o.x of dynamic code where a class of the program has a __getattribute__, a __setattr__ or a __delattr__,
whose names are _snk_get_attribute, _snk_set_attr and _snk_del_attr (compiler/ocaml/src/syntax/attribute_hooks.ml).
"""


def sets(obj):
    return hasattr(type(obj), "_snk_set_attr")


def dels(obj):
    return hasattr(type(obj), "_snk_del_attr")


def gets(obj):
    return hasattr(type(obj), "_snk_get_attribute")


def put(obj, name, value):
    """object.__setattr__(obj, name, value)"""
    __put__(obj, name, value)


def store(obj, name, value):
    """setattr(obj, name, value)"""
    if sets(obj):
        obj._snk_set_attr(name, value)
    else:
        setattr(obj, name, value)


def remove(obj, name):
    """delattr(obj, name)"""
    if dels(obj):
        obj._snk_del_attr(name)
    else:
        delattr(obj, name)


def remove_plain(obj, name):
    """object.__delattr__(obj, name)"""
    delattr(obj, name)


def get_plain(obj, name):
    """object.__getattribute__(obj, name)"""
    return getattr(obj, name)


def get(obj, name, *default):
    """getattr(obj, name): a __getattr__ is asked where the __getattribute__ raises AttributeError"""
    if not gets(obj):
        return getattr(obj, name, *default)
    try:
        try:
            return obj._snk_get_attribute(name)
        except AttributeError:
            if not hasattr(type(obj), "_snk_get_attr"):
                raise
            return obj._snk_get_attr(name)
    except AttributeError:
        if not default:
            raise
        return default[0]


def has(obj, name):
    """hasattr(obj, name)"""
    try:
        get(obj, name)
    except AttributeError:
        return False
    return True


class Root:
    """The base of classes that stand beside each other, each with a super().__setattr__()"""

    def _snk_get_attribute(self, name):
        return getattr(self, name)

    def _snk_set_attr(self, name, value):
        __put__(self, name, value)

    def _snk_del_attr(self, name):
        delattr(self, name)
