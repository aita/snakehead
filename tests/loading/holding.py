"""Containers that go over while the VM works on them (tests/loading_test.py): python holding.py DIR."""
import importlib
import sys

import sides

sys.path.insert(0, sys.argv[1])
importlib.import_module("held").main()
print(len(sides.kept) > 5)
