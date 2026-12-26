"""A module that is loaded finds the program's private names as they are written (tests/loading_test.py)."""
import importlib
import sys

import own_names

sys.path.insert(0, sys.argv[1])
n = own_names.Node(7)
importlib.import_module("own_names_plugin").run(n)
print(n._index, n._next(), own_names.Dice().randrange(100))
