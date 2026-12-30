# SPDX-License-Identifier: MIT
# snakehead: dynamic
"""math for dynamic code: prod, of numbers of any types (compiler/ocaml/src/syntax/twins.ml)."""


def prod(iterable, /, *, start=1):
    """Calculate the product of all the elements in the input iterable.

    The default start value for the product is 1.

    When the iterable is empty, return the start value.  This function is
    intended specifically for use with numeric values and may reject
    non-numeric types."""
    for x in iterable:
        start = start * x
    return start
