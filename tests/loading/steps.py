"""Iterators that plugins/stepping.py gives to typed code (tests/loading_test.py, STEPS)."""
import importlib
import sys

import steps_api

sys.path.insert(0, sys.argv[1])
importlib.import_module("stepping").main()
