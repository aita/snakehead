import importlib
import sys

sys.path.insert(0, sys.argv[1])
print("plugin", importlib.import_module("reads_import_plug").go())
