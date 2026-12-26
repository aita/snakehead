"""Imports the module that is importing it."""
import one

print("two sees", hasattr(one, "go"))


def back(x):
    return one.base(x)
