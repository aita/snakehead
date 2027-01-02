"""A module of the program whose function loads another, called from the top of a module that it imports itself."""
import importlib
import sys

sys.path.insert(0, sys.argv[1])


def load():
    return importlib.import_module("reads_called_plug").go()


def val():
    return V


import reads_called_mid

V: int = 3
