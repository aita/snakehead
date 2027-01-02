# snakehead: mode=python
"""Reads dynb.X through its functions and by its name, while dynb is still initialising."""
import dynb


def tried(h):
    try:
        print(h())
    except NameError as e:
        print("NameError", e)
    except AttributeError as e:
        print("AttributeError", str(e)[:36])


tried(dynb.f)
tried(dynb.g)
tried(lambda: dynb.X)
try:
    print(dynb.f())
except NameError as e:
    print(e)
