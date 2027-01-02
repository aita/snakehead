import importlib
import sys

sys.path.insert(0, sys.argv[1])
print("plugin", importlib.import_module("reads_inside_plug").go())
W: int = 4
