# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""complex(...) of dynamic code, of any values; and 0j for the runtimes, which make a negative number to a fractional power of it
(compiler/ocaml/src/syntax/complex_forms.ml)."""

from typing import Any

import snakehead_complex
from snakehead_complex import complex

_complex_zero(complex(0.0, 0.0))


def _special(x):
    """What x.__complex__() gives; None where x's class has none."""
    if x is None or isinstance(x, (int, float, str, bytes, bytearray, list, tuple, dict, set, frozenset, complex)) or not hasattr(x, "__complex__"):
        return None
    z = x.__complex__()
    if not isinstance(z, complex):
        raise TypeError(f"__complex__ returned non-complex (type {type(z).__name__})")
    return z


def _part(x, what):
    if isinstance(x, (int, float, complex)):
        return x
    if x is None or isinstance(x, (str, bytes, bytearray, list, tuple, dict, set, frozenset)) or not (hasattr(x, "__float__") or hasattr(x, "__index__")):
        raise TypeError(f"complex() argument {what} not {type(x).__name__}")
    return float(x)


def imaginary(x) -> Any:
    """What a literal is: 2j"""
    return complex(0.0, x)


def complex_number(x):
    """What cmath takes of any value"""
    if isinstance(x, complex):
        return x
    z = _special(x)
    if z is not None:
        return z
    if x is None or isinstance(x, (str, bytes, bytearray, list, tuple, dict, set, frozenset)) or not (isinstance(x, (int, float)) or hasattr(x, "__float__") or hasattr(x, "__index__")):
        raise TypeError(f"must be real number, not {type(x).__name__}")
    return complex(float(x), 0.0)


def make(*args, **kwargs) -> Any:
    """complex(real=0, imag=0)"""
    if len(args) + len(kwargs) > 2:
        raise TypeError(f"complex() takes at most 2 arguments ({len(args) + len(kwargs)} given)")
    if len(args) == 1 and not kwargs:
        x = args[0]
        if isinstance(x, str):
            return snakehead_complex.make(x)
        z = _special(x)
        return snakehead_complex.make(_part(x, "must be a string or a number,") if z is None else z)
    for name in kwargs:
        if name not in ("real", "imag"):
            raise TypeError(f"complex() got an unexpected keyword argument '{name}'")
        if (name == "real" and args) or (name == "imag" and len(args) == 2):
            raise TypeError(f"argument for complex() given by name ('{name}') and position ({1 if name == 'real' else 2})")
    real = args[0] if args else kwargs.get("real", 0)
    z = _special(real)
    real = _part(real, "'real' must be a real number,") if z is None else z
    if len(args) < 2 and "imag" not in kwargs:
        return snakehead_complex.make(real)
    return snakehead_complex.pair(real, _part(args[1] if len(args) > 1 else kwargs["imag"], "'imag' must be a real number,"))


def pair(real=0, imag=0) -> Any:
    """complex(real, imag)"""
    return make(real, imag)
