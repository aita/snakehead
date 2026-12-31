"""A program whose modules, loaded while it runs, have the standard library: its own datetime, re and decimal, and the rest beside them."""
import importlib
import sys

import std_api

sys.path.insert(0, sys.argv[1])


def caught(name: str) -> None:
    try:
        importlib.import_module(name)
    except ValueError as e:
        print(name, type(e).__name__, e, [e])
    except ImportError as e:
        print(type(e).__name__, e)


if len(sys.argv) > 2:
    caught(sys.argv[2])
    sys.exit()
print(std_api.words("a program of words"), std_api.price(), std_api.age(std_api.born()))
for name in ["std_shared", "std_many", "std_text", "std_data", "std_files", "std_tools", "std_calls", "std_held"]:
    print("--", name)
    importlib.import_module(name)
caught("std_raises")
