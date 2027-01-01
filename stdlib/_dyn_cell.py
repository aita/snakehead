# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""A variable that a nested generator of dynamic code shares with the functions around it (compiler/ocaml/src/syntax/cells.ml)."""


class cell:
    def __init__(self, name):
        self._snk_name = name

    def __getattr__(self, attr):
        raise NameError(f"cannot access free variable '{self._snk_name}' where it is not associated with a value in enclosing scope")


class env:
    """What the objects of a class of a function have of the function's variables, each object the ones of the run that it was made in."""

    def __init__(self, run, *values):
        self.run = run
        self.v = values

    def __copy__(self):
        return self

    def __deepcopy__(self, memo):
        return self


def given(e):
    if not isinstance(e, env):
        raise TypeError("an object of a class that reads the variables of the function it is defined in can be made only there, by the class's name: not supported by Snakehead yet")
    return e


def field_value(name, value):
    """A dataclass's computed default value, which each object is given: dataclasses refuses one of a class without a hash. (Asked of the
    object, whose own __hash__ runs: a class does not say that it has none. A tuple of lists has one, and an error of its own.)"""
    try:
        hash(value)
        return
    except Exception as e:
        if not isinstance(e, TypeError) or str(e) != f"unhashable type: '{type(value).__name__}'":
            return
    raise ValueError(f"mutable default {type(value)} for field {name} is not allowed: use default_factory")


def of_run(x, others, classes, e):
    """isinstance(x, others + classes), where an object of one of the classes counts only if it is of the run that e is of."""
    return isinstance(x, others) or (isinstance(x, classes) and x._snk_env.run is e.run)


def same(a, b):
    if type(a) is not type(b):
        return False
    if isinstance(a, (int, str, bytes)) or a is None:
        return a == b
    return not isinstance(a, float) and a is b


def once(ran, name, given, now):
    """The mark that a class statement of a function ran (compiler/ocaml/src/syntax/class_scopes.ml). A second run is an error, but where all
    that the class has of the function, [given] before and [now], is the same."""
    if ran and (now is None or not all(same(a, b) for a, b in zip(given, now))):
        raise TypeError(f"the class {name}, defined in a function, is made a second time, with other values: not supported by Snakehead yet (define it in the module)")
    return True
