# snakehead: mode=python
"""Reads dync.X through its functions and by its name, while dync is still initialising."""
import dync


def tried(h):
    try:
        print(h())
    except NameError as e:
        print("NameError", e)
    except AttributeError as e:
        print("AttributeError", str(e)[:36])


tried(dync.f)
tried(dync.g)
tried(lambda: dync.X)
try:
    print(dync.f())
except NameError as e:
    print(e)
