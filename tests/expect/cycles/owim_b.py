# expect-helper
"""f() reads owim_a.X; owim_a, imported below, calls f() at its top before it binds X."""


def f() -> int:
    # CPython: NameError (owim_a is not bound here yet); Snakehead: AttributeError
    return owim_a.X


import owim_a  # noqa: E402
