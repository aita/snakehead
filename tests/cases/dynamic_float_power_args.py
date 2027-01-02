# snakehead: mode=python
"""The OverflowError of a float power out of range has two args, the errno and the system's text of it."""

import errno


def power(x, y):
    try:
        print(x**y)
    except OverflowError as e:
        print(type(e).__name__, len(e.args), e.args[0] == errno.ERANGE, e.args[0], type(e.args[1]).__name__, str(e) == str(e.args), repr(e) == "OverflowError" + repr(e.args))


power(2.0, 0.5)
power(2.0, 1e9)
power(-10.0, 999.0)
power(1e200, 2)
