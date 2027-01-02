# SPDX-License-Identifier: MIT AND PSF-2.0
# snakehead: mode=python
"""Python part of the warnings subsystem.

Adapted from CPython 3.14's Lib/_py_warnings.py. Copyright (c) 2001 Python Software Foundation; All Rights Reserved. Used under the PSF License
Agreement, with the rest of CPython's LICENSE (stdlib/LICENSE-CPYTHON in this repository).

No frame can be asked who called it, so the compiler gives each call of warn() its own place, as _snk_place (compiler/ocaml/src/syntax/warn_places.ml).
That is what stacklevel=1 names. With a greater one the place shown is still the call's, and the module, which filters are asked about, counts as
__main__: a DeprecationWarning of a library is then shown rather than lost."""

from _dyn_functools import wraps
import _dyn_re as re
import sys
from snakehead_turns import Turns

__all__ = ["warn", "warn_explicit", "showwarning", "formatwarning", "filterwarnings", "simplefilter", "resetwarnings", "catch_warnings", "deprecated",
           "WarningMessage", "defaultaction", "filters", "onceregistry", "_filters_mutated"]

# filters contains a sequence of filter 5-tuples
# The components of the 5-tuple are:
# - an action: error, ignore, always, all, default, module, or once
# - a compiled regex that must match the warning message
# - a class representing the warning category
# - a compiled regex that must match the module that is being warned
# - a line number for the line being warning, or 0 to mean any line
# If either if the compiled regexs are None, match anything.
filters = []
defaultaction = "default"
onceregistry = {}
_lock = Turns()  # (no threading: a program that warns has no threads for it)
_version = 1
_registries = {}  # (what has been shown, by module: CPython's __warningregistry__ of each)
_texts = {}  # (the source line of each warning shown, by its file and number)
_log = None  # (the list that catch_warnings(record=True) fills)
_ACTIONS = ("error", "ignore", "always", "all", "default", "module", "once")


class WarningMessage:
    _WARNING_DETAILS = ("message", "category", "filename", "lineno", "file", "line", "source")

    def __init__(self, message, category, filename, lineno, file=None, line=None, source=None):
        self.message = message
        self.category = category
        self.filename = filename
        self.lineno = lineno
        self.file = file
        self.line = line
        self.source = source
        self._category_name = category.__name__ if category else None

    def __str__(self):
        return "{message : %r, category : %r, filename : %r, lineno : %s, line : %r}" % (self.message, self._category_name, self.filename, self.lineno, self.line)

    def __repr__(self):
        return f"<{type(self).__qualname__} {self}>"


def _format(msg):
    s = f"{msg.filename}:{msg.lineno}: {msg.category.__name__}: {msg.message}\n"
    line = _texts.get((msg.filename, msg.lineno)) if msg.line is None else msg.line
    if line:
        s += "  %s\n" % line.strip()
    return s


def _first_showwarning(message, category, filename, lineno, file=None, line=None):
    """Hook to write a warning to a file; replace if you like."""
    _show(WarningMessage(message, category, filename, lineno, file, line))


def _first_formatwarning(message, category, filename, lineno, line=None):
    """Function to format a warning the standard way."""
    return _format(WarningMessage(message, category, filename, lineno, None, line))


showwarning = _first_showwarning
formatwarning = _first_formatwarning


def _show(msg):
    if _log is not None:
        _log.append(msg)
        return
    if formatwarning is not _first_formatwarning:
        # warnings.formatwarning() was replaced
        text = formatwarning(msg.message, msg.category, msg.filename, msg.lineno, msg.line)
    else:
        text = _format(msg)
    try:
        if msg.file is None:
            sys.stderr.write(text)
        else:
            msg.file.write(text)
    except OSError:
        pass  # (the file, probably stderr, is invalid: this warning gets lost)


def _shown(msg):
    if showwarning is not _first_showwarning:
        # warnings.showwarning() was replaced
        if not callable(showwarning):
            raise TypeError("warnings.showwarning() must be set to a function or method")
        showwarning(msg.message, msg.category, msg.filename, msg.lineno, msg.file, msg.line)
        return
    _show(msg)


def filterwarnings(action, message="", category=Warning, module="", lineno=0, append=False):
    """Insert an entry into the list of warnings filters (at the front).

    'action' -- one of "error", "ignore", "always", "all", "default", "module",
                or "once"
    'message' -- a regex that the warning message must match
    'category' -- a class that the warning must be a subclass of
    'module' -- a regex that the module name must match
    'lineno' -- an integer line number, 0 matches all warnings
    'append' -- if true, append to the list of filters
    """
    if action not in _ACTIONS:
        raise ValueError(f"invalid action: {action!r}")
    if not isinstance(message, str):
        raise TypeError("message must be a string")
    if not isinstance(category, type) or not issubclass(category, Warning):
        raise TypeError("category must be a Warning subclass")
    if not isinstance(module, str):
        raise TypeError("module must be a string")
    _check_line(lineno)
    of_text = re.compile(message, 2) if message else None
    of_module = re.compile(module) if module else None
    _add_filter((action, of_text, category, of_module, lineno), append)


def simplefilter(action, category=Warning, lineno=0, append=False):
    """Insert a simple entry into the list of warnings filters (at the front).

    A simple filter matches all modules and messages.
    'action' -- one of "error", "ignore", "always", "all", "default", "module",
                or "once"
    'category' -- a class that the warning must be a subclass of
    'lineno' -- an integer line number, 0 matches all warnings
    'append' -- if true, append to the list of filters
    """
    if action not in _ACTIONS:
        raise ValueError(f"invalid action: {action!r}")
    _check_line(lineno)
    _add_filter((action, None, category, None, lineno), append)


def _check_line(lineno):
    if not isinstance(lineno, int):
        raise TypeError("lineno must be an int")
    if lineno < 0:
        raise ValueError("lineno must be an int >= 0")


def _filters_mutated():
    global _version
    with _lock:
        _version += 1


def _add_filter(item, append):
    with _lock:
        if not append:
            # Remove possible duplicate filters, so new one will be placed
            # in correct place. If append=True and duplicate exists, do nothing.
            if item in filters:
                filters.remove(item)
            filters.insert(0, item)
        elif item not in filters:
            filters.append(item)
        _filters_mutated()


def resetwarnings():
    """Clear the list of warning filters, so that no filters are active."""
    with _lock:
        filters.clear()
        _filters_mutated()


def warn(message, category=None, stacklevel=1, source=None, *, skip_file_prefixes=(), _snk_place=None):
    """Issue a warning, or maybe ignore it or raise an exception."""
    # Check if message is already a Warning object
    if isinstance(message, Warning):
        category = type(message)
    # Check category argument
    if category is None:
        category = UserWarning
    if not (isinstance(category, type) and issubclass(category, Warning)):
        raise TypeError("category must be a Warning subclass, not '{:s}'".format(type(category).__name__))
    if not isinstance(skip_file_prefixes, tuple):
        # The C version demands a tuple for implementation performance.
        raise TypeError("skip_file_prefixes must be a tuple of strs.")
    if _snk_place is None:
        filename, lineno, module = "<sys>", 0, "sys"  # (warn as a value: nobody knows who called)
    else:
        filename, lineno, module, text = _snk_place
        if text:
            _texts[(filename, lineno)] = text
    if stacklevel > 1 or skip_file_prefixes:
        module = "__main__"
    with _lock:
        registry = _registries.setdefault((filename, module), {})
    warn_explicit(message, category, filename, lineno, module, registry, source=source)


def warn_explicit(message, category, filename, lineno, module=None, registry=None, module_globals=None, source=None):
    """Issue a warning, or maybe ignore it or raise an exception."""
    lineno = int(lineno)
    if module is None:
        module = filename or "<unknown>"
        if module[-3:].lower() == ".py":
            module = module[:-3]
    if isinstance(message, Warning):
        text = str(message)
        category = type(message)
    else:
        text = message
        message = category(message)
    key = (text, category, lineno)
    with _lock:
        if registry is None:
            registry = {}
        if registry.get("version", 0) != _version:
            registry.clear()
            registry["version"] = _version
        # Quick test for common case
        if registry.get(key):
            return
        # Search the filters
        item = None
        action = defaultaction
        for item in filters:
            does, msg, cat, mod, ln = item
            if (msg is None or msg.match(text)) and issubclass(category, cat) and (mod is None or mod.match(module)) and (ln == 0 or lineno == ln):
                action = does
                break
        # Early exit actions
        if action == "ignore":
            return
        if action == "error":
            raise message
        # Other actions
        if action == "once":
            registry[key] = 1
            oncekey = (text, category)
            if onceregistry.get(oncekey):
                return
            onceregistry[oncekey] = 1
        elif action == "always" or action == "all":
            pass
        elif action == "module":
            registry[key] = 1
            altkey = (text, category, 0)
            if registry.get(altkey):
                return
            registry[altkey] = 1
        elif action == "default":
            registry[key] = 1
        else:
            # Unrecognized actions are errors
            raise RuntimeError("Unrecognized action (%r) in warnings.filters:\n %s" % (action, item))
    _shown(WarningMessage(message, category, filename, lineno, source=source))


class catch_warnings:
    """A context manager that copies and restores the warnings filter upon
    exiting the context.

    The 'record' argument specifies whether warnings should be captured by a
    custom implementation of warnings.showwarning() and be appended to a list
    returned by the context manager. Otherwise None is returned by the context
    manager. The objects appended to the list are arguments whose attributes
    mirror the arguments to showwarning().

    If the 'action' argument is not None, the remaining arguments are passed
    to warnings.simplefilter() as if it were called immediately on entering the
    context.
    """

    def __init__(self, *, record=False, module=None, action=None, category=Warning, lineno=0, append=False):
        """Specify whether to record warnings."""
        if module is not None:
            raise TypeError("catch_warnings(module=...) is not supported by Snakehead: there is one warnings module")
        self._record = record
        self._entered = False
        self._filter = None if action is None else (action, category, lineno, append)
        self._snk_saved = None

    def __repr__(self):
        return "%s(%s)" % (type(self).__name__, "record=True" if self._record else "")

    def __enter__(self):
        global filters, showwarning, _log
        if self._entered:
            raise RuntimeError("Cannot enter %r twice" % self)
        self._entered = True
        with _lock:
            self._snk_saved = (filters, showwarning, _log)
            filters = filters[:]
            _filters_mutated()
            log = None
            if self._record:
                log = _log = []
                showwarning = _first_showwarning
        if self._filter is not None:
            simplefilter(*self._filter)
        return log

    def __exit__(self, exc_type=None, exc=None, tb=None):
        global filters, showwarning, _log
        if not self._entered:
            raise RuntimeError("Cannot exit %r without entering first" % self)
        with _lock:
            filters, showwarning, _log = self._snk_saved
            _filters_mutated()


def deprecated(message, /, *, category=DeprecationWarning, stacklevel=1, _snk_place=None):
    """Indicate that a function or overload is deprecated.

    When this decorator is applied to an object, the type checker
    will generate a diagnostic on usage of the deprecated object.

    Usage:

        @deprecated("Use g instead")
        def f():
            pass

    The warning specified by *category* will be emitted at runtime
    on calls of deprecated functions.
    If the *category* is ``None``, no warning is emitted at runtime.

    The deprecation message passed to the decorator is saved in the
    ``__deprecated__`` attribute on the decorated object.

    See PEP 702 for details."""
    if not isinstance(message, str):
        raise TypeError(f"Expected an object of type str for 'message', not {type(message).__name__!r}")

    def marked(arg, /):
        if category is None:
            arg.__deprecated__ = message
            return arg
        if isinstance(arg, type):
            raise TypeError("warnings.deprecated() of a class is not supported by Snakehead yet, but with category=None")
        if not callable(arg):
            raise TypeError(f"@deprecated decorator with non-None category must be applied to a class or callable, not {arg!r}")

        @wraps(arg)
        def wrapper(*args, **kwargs):
            warn(message, category=category, stacklevel=stacklevel + 1, _snk_place=_snk_place)
            return arg(*args, **kwargs)

        arg.__deprecated__ = wrapper.__deprecated__ = message
        return wrapper

    return marked


filterwarnings("default", category=DeprecationWarning, module="__main__", append=True)
simplefilter("ignore", category=DeprecationWarning, append=True)
simplefilter("ignore", category=PendingDeprecationWarning, append=True)
simplefilter("ignore", category=ImportWarning, append=True)
simplefilter("ignore", category=ResourceWarning, append=True)
