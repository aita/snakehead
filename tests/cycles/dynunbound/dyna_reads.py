# snakehead: mode=python
"""Reads dyna.X through its functions and by its name, while dyna is still initialising."""
import dyna


def tried(h):
    try:
        print(h())
    except NameError as e:
        print("NameError", e)
    except AttributeError as e:
        print("AttributeError", str(e)[:36])


tried(dyna.f)
tried(dyna.g)
tried(lambda: dyna.X)
try:
    print(dyna.f())
except NameError as e:
    print(e)
