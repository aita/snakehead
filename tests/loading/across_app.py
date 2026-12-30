"""What each side assumes of the other (tests/loading_test.py): a module of plugins/across_*.py, by name."""
import importlib
import sys

import across

sys.path.insert(0, sys.argv[1])
importlib.import_module("across_" + sys.argv[2])
print(len(across.LOG))
