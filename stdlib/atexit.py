# SPDX-License-Identifier: MIT AND PSF-2.0
# snakehead: mode=python
"""allow programmer to define multiple exit functions to be executed
upon normal program termination.

Two public functions, register and unregister, are defined.

The docstrings are CPython 3.14's Modules/atexitmodule.c's. Copyright (c) 2001 Python Software Foundation; All Rights Reserved. Used under the PSF
License Agreement, with the rest of CPython's LICENSE (stdlib/LICENSE-CPYTHON in this repository).

They run where the program ends by itself, by sys.exit() or by an exception, after its threads and before the generators still open are closed; not
where a signal or os._exit() ends it. What a host runs has no such end: there nothing calls them but _run_exitfuncs()."""

import sys
import traceback

from collections.abc import Callable

from snakehead import cpp

__all__ = ["register", "unregister", "_clear", "_ncallbacks", "_run_exitfuncs"]


@cpp("snakehead::at_exit", raises=False, keeps=True, allocates="allocates a root")
def _at_exit(run: Callable[[], None]) -> None: ...


_functions = []


def register(func, /, *args, **kwargs):
    """Register a function to be executed upon normal program termination

    func - function to be called at exit
    args - optional arguments to pass to func
    kwargs - optional keyword arguments to pass to func

    func is returned to facilitate usage as a decorator."""
    if not callable(func):
        raise TypeError("the first argument must be callable")
    if not _functions:
        _at_exit(_run_exitfuncs)
    _functions.append((func, args, kwargs))
    return func


def unregister(func, /):
    """Unregister an exit function which was previously registered using
    atexit.register

        func - function to be unregistered"""
    _functions[:] = [f for f in _functions if f[0] != func]


def _clear():
    """Clear the list of previously registered exit functions."""
    _functions.clear()


def _ncallbacks():
    """Return the number of registered exit functions."""
    return len(_functions)


def _run_exitfuncs() -> None:
    """Run all registered exit functions.

    If a callback raises an exception, it is logged with sys.unraisablehook."""
    for func, args, kwargs in _functions[::-1]:
        try:
            func(*args, **kwargs)
        except BaseException:
            sys.stderr.write(f"Exception ignored in atexit callback {func!r}:\n")
            traceback.print_exc()
    _functions.clear()  # (and with them what a function registered now)
