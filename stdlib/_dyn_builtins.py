# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""The built-in functions as values in dynamic code: `f = max` is this module's max_, a function like
any other (Dynamic.built_ins), shown as <built-in function max>. A call that names one, max(a, b), is
the compiler's.
"""

import sys


def abs_(x, /):
    return abs(x)


def all_(iterable, /):
    return all(iterable)


def any_(iterable, /):
    return any(iterable)


def bin_(number, /):
    return bin(number)


def callable_(obj, /):
    return callable(obj)


def chr_(i, /):
    return chr(i)


def divmod_(x, y, /):
    return divmod(x, y)


def getattr_(obj, name, /, *default):
    return getattr(obj, name, *default)


def hasattr_(obj, name, /):
    return hasattr(obj, name)


def hash_(obj, /):
    return hash(obj)


def hex_(number, /):
    return hex(number)


def id_(obj, /):
    return id(obj)


def isinstance_(obj, class_or_tuple, /):
    if isinstance(class_or_tuple, tuple):
        return any([isinstance_(obj, c) for c in class_or_tuple])
    return isinstance(obj, class_or_tuple)


def iter_(obj, /):
    return iter(obj)


def len_(obj, /):
    return len(obj)


def max_(*args, **kwds):
    return max(*args, **kwds)


def min_(*args, **kwds):
    return min(*args, **kwds)


def next_(iterator, /, *default):
    if len(default) == 0:
        return next(iterator)
    if len(default) == 1:
        return next(iterator, default[0])
    raise TypeError(f"next expected at most 2 arguments, got {len(default) + 1}")


def oct_(number, /):
    return oct(number)


def ord_(c, /):
    return ord(c)


def pow_(base, exp, mod=None):
    return pow(base, exp) if mod is None else pow(base, exp, mod)


def _print_texts(sep, end):
    for name, text in (("sep", sep), ("end", end)):
        if text is not None and not isinstance(text, str):
            raise TypeError(f"{name} must be None or a string, not {type(text).__name__}")
    return " " if sep is None else sep, "\n" if end is None else end


# (each value is written before the next one's text is made, as CPython does)
def print_(*args, sep=" ", end="\n", file=None, flush=False):
    between, last = _print_texts(sep, end)
    first = True
    for a in args:
        if file is None:
            if not first:
                print(between, end="")
            print(str(a), end="")
        else:
            if not first:
                file.write(between)
            file.write(str(a))
        first = False
    if file is not None:
        file.write(last)
        if flush:
            file.flush()
    elif flush:
        print(last, end="", flush=True)
    else:
        print(last, end="")


# print(*args, file=sys.stderr)
def print_err_(*args, sep=" ", end="\n", flush=False):
    between, last = _print_texts(sep, end)
    first = True
    for a in args:
        if not first:
            print(between, end="", file=sys.stderr)
        print(str(a), end="", file=sys.stderr)
        first = False
    print(last, end="", file=sys.stderr)


def repr_(obj, /):
    return repr(obj)


def round_(number, ndigits=None):
    return round(number) if ndigits is None else round(number, ndigits)


def setattr_(obj, name, value, /):
    setattr(obj, name, value)


def sorted_(iterable, /, *, key=None, reverse=False):
    return sorted(iterable, key=key, reverse=reverse)


def sum_(iterable, /, start=0):
    return sum(iterable, start)


def missing_(name, imported):
    """A name that CPython's builtins do not have (compiler/ocaml/src/syntax/std_names.ml)."""
    if imported:
        raise ImportError(f"cannot import name {name!r} from 'builtins' (unknown location)")
    raise AttributeError(f"module 'builtins' has no attribute {name!r}")


def delegate_(it):
    """`yield from` an iterator that is no generator of dynamic code, as PEP 380 has it."""
    if type(it).__module__ == "builtins" and not hasattr(it, "send"):  # (a class of the program's may end with a value)
        for value in it:
            given = yield value
            if given is not None:
                it.send(given)  # (CPython's AttributeError)
        return None
    given = None
    thrown = None
    while True:
        try:
            if thrown is not None:
                if not hasattr(it, "throw"):
                    raise thrown
                value = it.throw(thrown)
            elif given is None:
                value = next(it)
            else:
                value = it.send(given)
        except StopIteration as stop:
            return stop.value
        thrown = None
        try:
            given = yield value
        except GeneratorExit:
            if hasattr(it, "close"):
                it.close()
            raise
        except BaseException as e:
            thrown = e


def bind_(name, names, kinds, given, defaults, args, keywords, module):
    """The arguments of super().m(*args, **kwds), one for each of the method's parameters: `kinds` a
    letter each (p before a /, n, * for *args, k after a *, K for **kwargs), `given` 1 where it has
    a default; `keywords` a dict for each keyword and each **kwds, in their order."""
    kwds = {}
    for part in keywords:
        for key in part:
            if key in kwds:
                raise TypeError(f"{module}{name}() got multiple values for keyword argument '{key}'")
            kwds[key] = part[key]
    values = list(defaults)
    have = [c == "1" for c in given]
    positional = [i for i, c in enumerate(kinds) if c in "pn"]
    for i, value in zip(positional, args):
        values[i] = value
        have[i] = True
    if "*" in kinds:
        values[kinds.index("*")] = tuple(args[len(positional):])
    elif len(args) > len(positional):
        least = len([i for i in positional if given[i] == "0"]) + 1
        most = len(positional) + 1
        takes = f"from {least} to {most} positional arguments" if least < most else f"{most} positional argument{'s' if most != 1 else ''}"
        raise TypeError(f"{name}() takes {takes} but {len(args) + 1} were given")
    rest = {}
    for key in kwds:
        at = [i for i, n in enumerate(names) if n == key and kinds[i] in "nk"]
        if at:
            if at[0] in positional[:len(args)]:
                raise TypeError(f"{name}() got multiple values for argument '{key}'")
            values[at[0]] = kwds[key]
            have[at[0]] = True
        elif "K" in kinds:
            rest[key] = kwds[key]
        else:
            raise TypeError(f"{name}() got an unexpected keyword argument '{key}'")
    if "K" in kinds:
        values[kinds.index("K")] = rest
    for what, letters in (("positional", "pn"), ("keyword-only", "k")):
        missing = [repr(names[i]) for i, c in enumerate(kinds) if c in letters and not have[i]]
        if missing:
            shown = missing[0] if len(missing) == 1 else " and ".join(missing) if len(missing) == 2 else ", ".join(missing[:-1]) + ", and " + missing[-1]
            raise TypeError(f"{name}() missing {len(missing)} required {what} argument{'s' if len(missing) > 1 else ''}: {shown}")
    return values
