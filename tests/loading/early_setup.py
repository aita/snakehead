import importlib
import sys
print("setup")
sys.path.insert(0, sys.argv[1])
E = importlib.import_module("early")
print("setup done", E.X)
