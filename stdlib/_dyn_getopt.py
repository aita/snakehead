# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""getopt for dynamic code (compiler/ocaml/src/syntax/twins.ml): the arguments and the long options as any sequence, and what is left of
the arguments as the sequence that they are, as CPython's slice of them is."""

import getopt as _typed


def _long(longopts):
    return [longopts] if isinstance(longopts, str) else list(longopts)


def getopt(args, shortopts, longopts=[]):
    """getopt(args, options[, long_options]) -> opts, args"""
    opts, rest = _typed._snk_getopt(list(args), shortopts, _long(longopts))
    return opts, args[len(args) - len(rest):]


def gnu_getopt(args, shortopts, longopts=[]):
    """getopt(args, options[, long_options]) -> opts, args"""
    return _typed._snk_gnu_getopt(list(args), shortopts, _long(longopts))
