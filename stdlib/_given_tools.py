# SPDX-License-Identifier: MIT AND PSF-2.0
# snakehead: mode=python
"""Functions and classes that are generic in typed code, as values of dynamic code, for the modules that a program loads while it
runs (compiler/ocaml/src/semantic/given_std.ml). From CPython 3.14's Lib/contextlib.py.
Copyright (c) 2001 Python Software Foundation; All Rights Reserved. Used under the PSF License Agreement (stdlib/LICENSE-CPYTHON in
this repository).
"""

import gc


def gc_collect(generation=2):
    """Run the garbage collector. (CPython gives the number of objects that it found; here it is always 0.)"""
    if generation < 0 or generation > 2:
        raise ValueError("invalid generation")
    gc.collect()
    return 0


class contextlib_suppress:
    """Context manager to suppress specified exceptions"""

    def __init__(self, *exceptions):
        self._snk_exceptions = exceptions

    def __enter__(self):
        pass

    def __exit__(self, exctype, excinst, exctb):
        return isinstance(excinst, self._snk_exceptions)


class contextlib_closing:
    """Context to automatically close something at the end of a block."""

    def __init__(self, thing):
        self.thing = thing

    def __enter__(self):
        return self.thing

    def __exit__(self, *exc_info):
        self.thing.close()


class contextlib_nullcontext:
    """Context manager that does no additional processing."""

    def __init__(self, enter_result=None):
        self.enter_result = enter_result

    def __enter__(self):
        return self.enter_result

    def __exit__(self, *excinfo):
        pass
